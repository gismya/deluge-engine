#include "send/udp_link.h"

#include <arpa/inet.h>
#include <cerrno>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <netinet/in.h>
#include <poll.h>
#include <sys/socket.h>
#include <unistd.h>

namespace deluge::engine::send {

namespace {

bool parsePort(std::string_view s, int* out) {
	if (s.empty() || s.size() > 5) {
		return false;
	}
	int val = 0;
	for (char c : s) {
		if (c < '0' || c > '9') {
			return false;
		}
		val = val * 10 + (c - '0');
	}
	if (val <= 0 || val > 65535) {
		return false;
	}
	*out = val;
	return true;
}

} // namespace

bool parseUdpSpec(std::string_view spec, int* listenPortOut, int* sendPortOut, std::string* errorOut) {
	const size_t colon = spec.find(':');
	if (colon == std::string_view::npos || spec.find(':', colon + 1) != std::string_view::npos) {
		if (errorOut != nullptr) {
			*errorOut = "UDP spec must be LISTEN:SEND (got '" + std::string(spec) + "')";
		}
		return false;
	}
	int listenPort = 0;
	int sendPort = 0;
	if (!parsePort(spec.substr(0, colon), &listenPort) || !parsePort(spec.substr(colon + 1), &sendPort)) {
		if (errorOut != nullptr) {
			*errorOut = "UDP ports must be 1..65535 (got '" + std::string(spec) + "')";
		}
		return false;
	}
	if (listenPortOut != nullptr) {
		*listenPortOut = listenPort;
	}
	if (sendPortOut != nullptr) {
		*sendPortOut = sendPort;
	}
	return true;
}

UdpLink::~UdpLink() {
	close();
}

bool UdpLink::open(int listenPort, int sendPort, std::string* errorOut) {
	close();
	auto fail = [&](const char* what) {
		if (errorOut != nullptr) {
			*errorOut = std::string(what) + ": " + std::strerror(errno);
		}
		close();
		return false;
	};
	if (listenPort < 0 || listenPort > 65535 || sendPort <= 0 || sendPort > 65535) {
		errno = EINVAL;
		return fail("udp_link ports");
	}

	sock_ = ::socket(AF_INET, SOCK_DGRAM, 0);
	if (sock_ < 0) {
		return fail("socket");
	}
	(void)::fcntl(sock_, F_SETFD, FD_CLOEXEC);
	if (::fcntl(sock_, F_SETFL, O_NONBLOCK) != 0) {
		return fail("fcntl");
	}

	sockaddr_in me{};
	me.sin_family = AF_INET;
	me.sin_port = htons(static_cast<uint16_t>(listenPort));
	me.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
	if (::bind(sock_, reinterpret_cast<const sockaddr*>(&me), sizeof(me)) != 0) {
		return fail("bind");
	}

	socklen_t meLen = sizeof(me);
	if (::getsockname(sock_, reinterpret_cast<sockaddr*>(&me), &meLen) != 0) {
		return fail("getsockname");
	}
	boundListenPort_ = static_cast<int>(ntohs(me.sin_port));
	sendPort_ = sendPort;
	rxBuf_.clear();
	return true;
}

void UdpLink::close() {
	if (sock_ >= 0) {
		::close(sock_);
		sock_ = -1;
	}
	boundListenPort_ = 0;
	sendPort_ = 0;
	rxBuf_.clear();
}

bool UdpLink::send(const uint8_t* data, size_t len, std::string* errorOut) {
	if (sock_ < 0) {
		if (errorOut != nullptr) {
			*errorOut = "UDP link is not open";
		}
		return false;
	}
	if (data == nullptr || len == 0) {
		if (errorOut != nullptr) {
			*errorOut = "empty SysEx message";
		}
		return false;
	}
	sockaddr_in peer{};
	peer.sin_family = AF_INET;
	peer.sin_port = htons(static_cast<uint16_t>(sendPort_));
	peer.sin_addr.s_addr = htonl(INADDR_LOOPBACK);

	ssize_t sent = 0;
	do {
		sent = ::sendto(sock_, data, len, 0, reinterpret_cast<const sockaddr*>(&peer), sizeof(peer));
	} while (sent < 0 && errno == EINTR);

	if (sent < 0 || static_cast<size_t>(sent) != len) {
		if (errorOut != nullptr) {
			*errorOut = std::string("sendto: ") + std::strerror(errno);
		}
		return false;
	}
	return true;
}

bool UdpLink::extractMessage(std::vector<uint8_t>& out) {
	while (!rxBuf_.empty()) {
		size_t start = rxBuf_.size();
		for (size_t i = 0; i < rxBuf_.size(); ++i) {
			if (rxBuf_[i] == 0xF0) {
				start = i;
				break;
			}
		}
		if (start == rxBuf_.size()) {
			rxBuf_.clear();
			return false;
		}
		if (start > 0) {
			rxBuf_.erase(rxBuf_.begin(), rxBuf_.begin() + static_cast<std::ptrdiff_t>(start));
		}

		bool restarted = false;
		for (size_t i = 1; i < rxBuf_.size(); ++i) {
			const uint8_t b = rxBuf_[i];
			if (b == 0xF7) {
				out.assign(rxBuf_.begin(), rxBuf_.begin() + static_cast<std::ptrdiff_t>(i + 1));
				rxBuf_.erase(rxBuf_.begin(), rxBuf_.begin() + static_cast<std::ptrdiff_t>(i + 1));
				return true;
			}
			if (b == 0xF0) {
				// Truncated prior SysEx; restart at the new 0xF0.
				rxBuf_.erase(rxBuf_.begin(), rxBuf_.begin() + static_cast<std::ptrdiff_t>(i));
				restarted = true;
				break;
			}
			if ((b & 0x80u) != 0) {
				// Non-realtime status byte aborts the incomplete SysEx.
				rxBuf_.erase(rxBuf_.begin(), rxBuf_.begin() + static_cast<std::ptrdiff_t>(i + 1));
				restarted = true;
				break;
			}
		}
		if (!restarted) {
			if (rxBuf_.size() > 65536) {
				rxBuf_.clear();
			}
			return false;
		}
	}
	return false;
}

bool UdpLink::receive(std::vector<uint8_t>& out, std::chrono::milliseconds timeout, std::string* errorOut) {
	if (errorOut != nullptr) {
		errorOut->clear();
	}
	if (sock_ < 0) {
		if (errorOut != nullptr) {
			*errorOut = "UDP link is not open";
		}
		return false;
	}
	if (extractMessage(out)) {
		return true;
	}

	const auto deadline = std::chrono::steady_clock::now() + timeout;
	uint8_t buf[65536];
	while (true) {
		const auto now = std::chrono::steady_clock::now();
		if (now >= deadline) {
			return false;
		}
		const auto leftMs = std::chrono::duration_cast<std::chrono::milliseconds>(deadline - now).count();
		const int pollTimeout = leftMs > 0 ? static_cast<int>(leftMs) : 1;

		pollfd pfd{};
		pfd.fd = sock_;
		pfd.events = POLLIN;
		const int rc = ::poll(&pfd, 1, pollTimeout);
		if (rc < 0) {
			if (errno == EINTR) {
				continue;
			}
			if (errorOut != nullptr) {
				*errorOut = std::string("poll: ") + std::strerror(errno);
			}
			return false;
		}
		if (rc == 0) {
			return false;
		}
		if ((pfd.revents & (POLLERR | POLLHUP | POLLNVAL)) != 0) {
			if (errorOut != nullptr) {
				*errorOut = "UDP socket error";
			}
			return false;
		}

		const ssize_t n = ::recvfrom(sock_, buf, sizeof(buf), 0, nullptr, nullptr);
		if (n < 0) {
			if (errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK) {
				continue;
			}
			if (errorOut != nullptr) {
				*errorOut = std::string("recvfrom: ") + std::strerror(errno);
			}
			return false;
		}
		for (ssize_t i = 0; i < n; ++i) {
			// Real-time bytes (clock etc., 0xF8..0xFF) may appear inside SysEx on DIN.
			if (buf[i] < 0xF8) {
				rxBuf_.push_back(buf[i]);
			}
		}
		if (extractMessage(out)) {
			return true;
		}
	}
}

} // namespace deluge::engine::send
