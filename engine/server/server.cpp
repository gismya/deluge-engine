#include "server/server.h"
#include "server/framing.h"

#include <algorithm>
#include <atomic>
#include <cerrno>
#include <chrono>
#include <condition_variable>
#include <csignal>
#include <cstdio>
#include <cstring>
#include <fcntl.h>
#include <mutex>
#include <poll.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <thread>
#include <unistd.h>

namespace deluge::engine::server {

namespace {

std::atomic<bool> gStopRequested{false};

void handleSignal(int) {
	gStopRequested.store(true, std::memory_order_relaxed);
}

void logTrace(const char* direction, const google::protobuf::Message& msg) {
	std::string formatted = formatTrace(msg);
	std::fprintf(stderr, "[trace] %s %s\n", direction, formatted.c_str());
	std::fflush(stderr);
}

class SocketSender final : public MessageSender {
public:
	SocketSender(int fd, bool trace) : fd_(fd), trace_(trace) {}

	bool send(const proto::FromEngine& msg) override {
		std::lock_guard<std::mutex> lock(mu_);
		if (trace_) {
			logTrace("->", msg);
		}
		return writeProtoFrame(fd_, msg);
	}

private:
	int fd_;
	bool trace_;
	std::mutex mu_;
};

class ScopedFd {
public:
	explicit ScopedFd(int fd = -1) : fd_(fd) {}
	~ScopedFd() { reset(); }
	ScopedFd(const ScopedFd&) = delete;
	ScopedFd& operator=(const ScopedFd&) = delete;

	int get() const { return fd_; }
	void reset(int next = -1) {
		if (fd_ >= 0) {
			::close(fd_);
		}
		fd_ = next;
	}

private:
	int fd_;
};

class ScopedSocketFile {
public:
	explicit ScopedSocketFile(std::string path) : path_(std::move(path)) {}
	~ScopedSocketFile() {
		if (!path_.empty()) {
			::unlink(path_.c_str());
		}
	}
	ScopedSocketFile(const ScopedSocketFile&) = delete;
	ScopedSocketFile& operator=(const ScopedSocketFile&) = delete;

private:
	std::string path_;
};

proto::FromEngine heartbeatMessage(const HeartbeatStats& stats) {
	proto::FromEngine out;
	auto* hb = out.mutable_heartbeat();
	hb->set_voices(stats.voices);
	hb->set_cpu_load(stats.cpuLoad);
	hb->set_underruns(stats.underruns);
	return out;
}

// Spec §7.7: Heartbeat comes from the protocol thread, so a long wait elsewhere never looks like a hang. The handler's
// onShutdown can wait a long time: LiveHandler's waits for a first boot to finish, card image build included (it has
// no cancel). So it runs on a thread of its own, and this one goes on sending Heartbeats every `interval` until it
// returns; only then does the socket close (runServer). The app then sees the Engine alive until the socket closes and
// reads the exit status within its 1 s grace (G7): a card change during the first card build is a planned restart
// (75), not a HANG. The Heartbeats repeat `last` (the stats of the last one sent): heartbeatStats isn't called while
// onShutdown takes the handler apart. A send that fails (the client has gone) ends the Heartbeats, not the wait.
void shutDownWithHeartbeats(RequestHandler& handler, MessageSender& sender, std::chrono::milliseconds interval,
                            std::chrono::steady_clock::time_point nextHeartbeat, const HeartbeatStats& last) {
	std::mutex mutex;
	std::condition_variable cv;
	bool done = false;
	std::thread stopper([&] {
		handler.onShutdown();
		{
			std::lock_guard<std::mutex> lock(mutex);
			done = true;
		}
		cv.notify_all();
	});
	const proto::FromEngine heartbeat = heartbeatMessage(last);
	bool sending = true;
	std::unique_lock<std::mutex> lock(mutex);
	while (!cv.wait_until(lock, nextHeartbeat, [&] { return done; })) {
		if (sending) {
			lock.unlock();
			sending = sender.send(heartbeat);
			lock.lock();
		}
		const auto now = std::chrono::steady_clock::now();
		do {
			nextHeartbeat += interval;
		} while (nextHeartbeat <= now);
	}
	lock.unlock();
	stopper.join();
}

void disableSigpipe(int fd) {
#ifdef SO_NOSIGPIPE
	int one = 1;
	(void)::setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
#else
	(void)fd;
#endif
}

} // namespace

void requestServerStop() {
	gStopRequested.store(true, std::memory_order_relaxed);
}

int serveClientFd(int clientFd, const ServerConfig& config, RequestHandler& handler) {
	disableSigpipe(clientFd);

	// Put the socket in non-blocking mode so reads never starve Heartbeat emission.
	const int flags = ::fcntl(clientFd, F_GETFL, 0);
	if (flags >= 0) {
		(void)::fcntl(clientFd, F_SETFL, flags | O_NONBLOCK);
	}

	SocketSender sender(clientFd, config.trace);

	// Spec §7.2: first message is always Hello.
	proto::FromEngine helloEnvelope;
	auto* hello = helloEnvelope.mutable_hello();
	hello->set_protocol_version(proto::PROTOCOL_VERSION_CURRENT);
	hello->set_engine_version(config.engineVersion);
	hello->set_firmware_commit(config.firmwareCommit);
	for (const std::string& cap : handler.capabilities()) {
		hello->add_capabilities(cap);
	}
	if (!sender.send(helloEnvelope)) {
		handler.onShutdown();
		return 0;
	}
	handler.onConnect(sender);

	const auto interval = std::max(config.heartbeatInterval, std::chrono::milliseconds(1));
	auto nextHeartbeat = std::chrono::steady_clock::now() + interval;
	HeartbeatStats lastStats = handler.heartbeatStats();
	// The ways out once connected: Heartbeats go on until onShutdown returns (spec §7.7).
	auto shutDown = [&] { shutDownWithHeartbeats(handler, sender, interval, nextHeartbeat, lastStats); };

	FrameBuffer rx;
	uint8_t chunk[8192];

	while (!gStopRequested.load(std::memory_order_relaxed)) {
		const auto now = std::chrono::steady_clock::now();
		int timeoutMs = 0;
		if (nextHeartbeat > now) {
			const auto rem = std::chrono::duration_cast<std::chrono::milliseconds>(nextHeartbeat - now);
			timeoutMs = static_cast<int>(std::min<int64_t>(rem.count(), 1000));
			if (timeoutMs == 0) {
				timeoutMs = 1;
			}
		}

		struct pollfd pfd {};
		pfd.fd = clientFd;
		pfd.events = POLLIN;
		const int pr = ::poll(&pfd, 1, timeoutMs);
		if (pr < 0) {
			if (errno == EINTR) {
				continue;
			}
			std::fprintf(stderr, "serve: poll failed: %s\n", std::strerror(errno));
			shutDown();
			return 1;
		}

		if (pr > 0 && (pfd.revents & (POLLIN | POLLHUP | POLLERR))) {
			// Frames are taken out after every chunk read, so a header claiming more than 16 MiB is refused before
			// its payload piles up in `rx`.
			enum class Next { Read, Stop };
			auto takeFrames = [&]() -> Next {
				std::string payload;
				while (true) {
					const FrameBuffer::Status st = rx.next(payload);
					if (st == FrameBuffer::Status::NeedMore) {
						return Next::Read;
					}
					if (st == FrameBuffer::Status::FrameTooLarge) {
						std::fprintf(stderr, "serve: rejecting frame larger than %u bytes\n", kMaxFrameBytes);
						(void)sender.send(makeErrorReply("frame", "frame exceeds 16 MiB limit"));
						return Next::Stop;
					}
					proto::ToEngine msg;
					if (!msg.ParseFromString(payload)) {
						std::fprintf(stderr, "serve: invalid ToEngine protobuf payload (%zu bytes)\n", payload.size());
						if (!sender.send(makeErrorReply("parse", "invalid ToEngine protobuf payload"))) {
							return Next::Stop;
						}
						continue;
					}
					if (config.trace) {
						logTrace("<-", msg);
					}
					if (msg.kind_case() == proto::ToEngine::kShutdown) {
						return Next::Stop;
					}
					handler.handle(msg, sender);
				}
			};
			bool eof = false;
			while (true) {
				ssize_t n = ::read(clientFd, chunk, sizeof(chunk));
				if (n > 0) {
					rx.append(chunk, static_cast<size_t>(n));
					if (takeFrames() == Next::Stop) {
						shutDown();
						return 0;
					}
					continue;
				}
				if (n == 0) {
					eof = true;
					break;
				}
				if (errno == EINTR) {
					continue;
				}
				if (errno == EAGAIN || errno == EWOULDBLOCK) {
					break;
				}
				eof = true;
				break;
			}
			if (eof) {
				shutDown();
				return 0;
			}
		}

		const auto after = std::chrono::steady_clock::now();
		if (after >= nextHeartbeat) {
			lastStats = handler.heartbeatStats();
			if (!sender.send(heartbeatMessage(lastStats))) {
				handler.onShutdown(); // the client has gone: nobody to send Heartbeats to
				return 0;
			}
			do {
				nextHeartbeat += interval;
			} while (nextHeartbeat <= after);
		}
	}

	shutDown();
	return 0;
}

int runServer(const ServerConfig& config, RequestHandler& handler) {
	if (config.socketPath.empty()) {
		std::fprintf(stderr, "serve: --socket PATH is required\n");
		return 2;
	}

	struct sockaddr_un addr {};
	if (config.socketPath.size() >= sizeof(addr.sun_path)) {
		std::fprintf(stderr, "serve: socket path too long (%zu >= %zu bytes): %s\n", config.socketPath.size(),
		             sizeof(addr.sun_path), config.socketPath.c_str());
		return 2;
	}

	gStopRequested.store(false, std::memory_order_relaxed);
	std::signal(SIGPIPE, SIG_IGN);
	struct sigaction sa {};
	sa.sa_handler = handleSignal;
	sigemptyset(&sa.sa_mask);
	sa.sa_flags = 0; // no SA_RESTART so accept/poll wake promptly
	::sigaction(SIGINT, &sa, nullptr);
	::sigaction(SIGTERM, &sa, nullptr);

	struct stat st {};
	if (::lstat(config.socketPath.c_str(), &st) == 0) {
		if (!S_ISSOCK(st.st_mode)) {
			std::fprintf(stderr, "serve: refusing to overwrite non-socket path: %s\n", config.socketPath.c_str());
			return 1;
		}
		if (::unlink(config.socketPath.c_str()) != 0) {
			std::fprintf(stderr, "serve: failed to remove stale socket %s: %s\n", config.socketPath.c_str(),
			             std::strerror(errno));
			return 1;
		}
	}

	ScopedFd listenFd(::socket(AF_UNIX, SOCK_STREAM, 0));
	if (listenFd.get() < 0) {
		std::fprintf(stderr, "serve: socket() failed: %s\n", std::strerror(errno));
		return 1;
	}
	// Close-on-exec: a render worker or `list` helper (E15) must not hold the socket open after serve exits.
	::fcntl(listenFd.get(), F_SETFD, FD_CLOEXEC);

	addr.sun_family = AF_UNIX;
	std::memcpy(addr.sun_path, config.socketPath.c_str(), config.socketPath.size() + 1);
	if (::bind(listenFd.get(), reinterpret_cast<struct sockaddr*>(&addr), sizeof(addr)) != 0) {
		std::fprintf(stderr, "serve: bind(%s) failed: %s\n", config.socketPath.c_str(), std::strerror(errno));
		return 1;
	}
	ScopedSocketFile unlinkGuard(config.socketPath);

	if (::listen(listenFd.get(), 1) != 0) {
		std::fprintf(stderr, "serve: listen(%s) failed: %s\n", config.socketPath.c_str(), std::strerror(errno));
		return 1;
	}

	std::fprintf(stderr, "deluge-engine serve: listening on %s (audio=%s)\n", config.socketPath.c_str(),
	             config.audioDevice.c_str());
	std::fflush(stderr);

	int clientRaw = -1;
	while (!gStopRequested.load(std::memory_order_relaxed)) {
		clientRaw = ::accept(listenFd.get(), nullptr, nullptr);
		if (clientRaw >= 0) {
			::fcntl(clientRaw, F_SETFD, FD_CLOEXEC);
			break;
		}
		if (errno == EINTR) {
			continue;
		}
		std::fprintf(stderr, "serve: accept() failed: %s\n", std::strerror(errno));
		return 1;
	}
	if (clientRaw < 0) {
		return 0;
	}

	ScopedFd clientFd(clientRaw);
	// Spec §7.1: one client at a time. Stop listening once connected.
	listenFd.reset();

	return serveClientFd(clientFd.get(), config, handler);
}

} // namespace deluge::engine::server
