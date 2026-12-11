// `serve`'s card and Piece commands (E15). See pieces_handler.h.
#include "server/pieces_handler.h"

#include "platform/host_platform.h"
#include "server/framing.h"
#include "server/render_messages.h"
#include "server/roll_messages.h"

#include <algorithm>
#include <atomic>
#include <cerrno>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <optional>
#include <poll.h>
#include <random>
#include <spawn.h>
#include <sys/wait.h>
#include <unistd.h>

extern char** environ;

namespace deluge::engine::server {

struct PiecesHandler::Child {
	pid_t pid = -1;
	int fd = -1;                    // the child's stdout
	std::atomic<bool> killed{false}; // serve killed it (cancelled, superseded, shutting down)
	void kill() {
		killed = true;
		if (pid > 0) {
			::kill(pid, SIGKILL);
		}
	}
};

struct PiecesHandler::RenderJob {
	std::string id;
	std::string wavPath;
	proto::Recipe recipe; // as sent: RenderDone gives its XML picks back (restoreXmlPicks)
	std::vector<std::string> args;
	Child child;
	bool cancelled = false; // guarded by mutex_
};

struct PiecesHandler::RollJob {
	std::string id;
	std::string templateId;
	uint32_t rollNumber = 0;
	std::string basePath; // an area roll's base, in a temporary file serve removes once the worker is gone
	std::vector<std::string> args;
	Child child;
	bool started = false;   // guarded by mutex_
	bool cancelled = false; // guarded by mutex_
};

namespace {

void removeFile(const std::string& path) {
	if (!path.empty()) {
		::unlink(path.c_str());
	}
}

// `bytes` in a new file in the temporary folder (mkstemps: a fresh name each time, never another's file).
bool writeTempFile(const std::string& stem, const std::string& bytes, std::string* path, std::string* error) {
	const char* tmp = std::getenv("TMPDIR");
	std::string name = std::string(tmp != nullptr && *tmp != '\0' ? tmp : "/tmp");
	if (name.back() != '/') {
		name += '/';
	}
	name += stem + "-XXXXXX.xml";
	std::vector<char> buf(name.begin(), name.end());
	buf.push_back('\0');
	const int fd = ::mkstemps(buf.data(), 4);
	if (fd < 0) {
		*error = std::string("mkstemps: ") + std::strerror(errno);
		return false;
	}
	size_t done = 0;
	while (done < bytes.size()) {
		const ssize_t n = ::write(fd, bytes.data() + done, bytes.size() - done);
		if (n <= 0) {
			*error = std::string("write: ") + std::strerror(errno);
			::close(fd);
			::unlink(buf.data());
			return false;
		}
		done += static_cast<size_t>(n);
	}
	::close(fd);
	*path = buf.data();
	return true;
}

} // namespace

namespace detail {

bool spawnChild(const std::string& binary, const std::vector<std::string>& args, pid_t* pid, int* fd,
                std::string* error) {
	int fds[2];
	if (::pipe(fds) != 0) {
		*error = std::string("pipe: ") + std::strerror(errno);
		return false;
	}
	// The flag comes a moment after pipe(); a child spawned inside that moment gets no fd its file actions don't name
	// anyway (POSIX_SPAWN_CLOEXEC_DEFAULT, here and in card_image.cpp's runProcess).
	::fcntl(fds[0], F_SETFD, FD_CLOEXEC);
	::fcntl(fds[1], F_SETFD, FD_CLOEXEC);
	posix_spawn_file_actions_t actions;
	posix_spawn_file_actions_init(&actions);
	posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0);
	posix_spawn_file_actions_adddup2(&actions, fds[1], STDOUT_FILENO);
	posix_spawn_file_actions_addinherit_np(&actions, STDERR_FILENO); // serve's log
	posix_spawnattr_t attr;
	posix_spawnattr_init(&attr);
	sigset_t defaults;
	sigemptyset(&defaults);
	sigaddset(&defaults, SIGPIPE);
	sigaddset(&defaults, SIGINT);
	sigaddset(&defaults, SIGTERM);
	posix_spawnattr_setsigdefault(&attr, &defaults);
	sigset_t mask;
	sigemptyset(&mask);
	posix_spawnattr_setsigmask(&attr, &mask);
	posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_CLOEXEC_DEFAULT);

	std::vector<char*> argv;
	argv.push_back(const_cast<char*>(binary.c_str()));
	for (const std::string& a : args) {
		argv.push_back(const_cast<char*>(a.c_str()));
	}
	argv.push_back(nullptr);
	const int rc = ::posix_spawn(pid, binary.c_str(), &actions, &attr, argv.data(), environ);
	posix_spawn_file_actions_destroy(&actions);
	posix_spawnattr_destroy(&attr);
	::close(fds[1]);
	if (rc != 0) {
		::close(fds[0]);
		*error = "cannot start " + binary + ": " + std::strerror(rc);
		return false;
	}
	*fd = fds[0];
	return true;
}

} // namespace detail

namespace {

using detail::spawnChild;

enum class ReadEnd { Eof, Stalled };

// Reads frames from `fd` until it closes, or until nothing arrives for `stall`.
template <typename OnFrame>
ReadEnd readFrames(int fd, std::chrono::milliseconds stall, OnFrame onFrame) {
	for (;;) {
		struct pollfd p {fd, POLLIN, 0};
		const int n = ::poll(&p, 1, static_cast<int>(stall.count()));
		if (n < 0 && errno == EINTR) {
			continue;
		}
		if (n == 0) {
			return ReadEnd::Stalled;
		}
		proto::FromEngine msg;
		if (n < 0 || readProtoFrame(fd, msg) != ReadStatus::Ok) {
			return ReadEnd::Eof;
		}
		onFrame(msg);
	}
}

// Waits for the child to exit without reaping it, so its pid can't be reused while serve might still kill it.
void waitExit(pid_t pid) {
	siginfo_t info;
	while (::waitid(P_PID, static_cast<id_t>(pid), &info, WEXITED | WNOWAIT) < 0 && errno == EINTR) {
	}
}

// Reaps an exited child (after waitExit()).
int reap(pid_t pid) {
	int status = 0;
	while (::waitpid(pid, &status, 0) < 0 && errno == EINTR) {
	}
	return status;
}

std::string describeExit(int status) {
	if (WIFEXITED(status)) {
		return "exited with status " + std::to_string(WEXITSTATUS(status));
	}
	if (WIFSIGNALED(status)) {
		return std::string("was killed by signal ") + std::to_string(WTERMSIG(status));
	}
	return "ended";
}

// What a worker's job reports when the worker is gone without a terminal message of its own to pass on.
struct WorkerFailure {
	std::string text;
	std::string freezeCode;
};

// None when the worker's own RenderDone/RenderFailed or RollDone/RollFailed goes out: not cancelled, not stalled, and
// it sent one. `worker` names it in the text ("render worker").
std::optional<WorkerFailure> workerFailure(const std::string& worker, bool cancelled, bool stalled, bool sentTerminal,
                                           int status, std::chrono::milliseconds stallTimeout) {
	if (cancelled) {
		return WorkerFailure{"cancelled", ""};
	}
	if (stalled) {
		return WorkerFailure{"the " + worker + " made no progress for " + std::to_string(stallTimeout.count() / 1000)
		                         + " s and was stopped",
		                     "HANG"};
	}
	if (sentTerminal) {
		return std::nullopt;
	}
	const bool froze = WIFEXITED(status) && WEXITSTATUS(status) == platform::kFreezeExitCode;
	return WorkerFailure{"the " + worker + " " + describeExit(status), froze ? "UNKNOWN" : ""};
}

proto::FromEngine cardError(const std::string& text) {
	proto::FromEngine msg;
	msg.mutable_card_status()->mutable_error()->set_text(text);
	return msg;
}

} // namespace

PiecesHandler::PiecesHandler(PiecesConfig config) : config_(std::move(config)), cardFolder_(config_.cardFolder) {}

PiecesHandler::~PiecesHandler() {
	onShutdown();
}

std::string PiecesHandler::cardFolder() {
	std::lock_guard<std::mutex> lock(mutex_);
	return cardFolder_;
}

void PiecesHandler::handle(const proto::ToEngine& msg, MessageSender& sender) {
	joinFinished();
	switch (msg.kind_case()) {
	case proto::ToEngine::kSetCard:
		setCard(msg.set_card(), sender);
		return;
	case proto::ToEngine::kRenderPiece:
		renderPiece(msg.render_piece(), sender);
		return;
	case proto::ToEngine::kCancelRender:
		cancelRender(msg.cancel_render(), sender);
		return;
	case proto::ToEngine::kRoll:
		roll(msg.roll(), std::string{}, sender);
		return;
	default:
		RequestHandler::handle(msg, sender);
	}
}

void PiecesHandler::setCard(const proto::SetCard& msg, MessageSender& sender) {
	if (msg.folder().empty()) {
		sender.send(cardError("SetCard needs a folder"));
		return;
	}
	std::lock_guard<std::mutex> lock(mutex_);
	if (stopping_) {
		return;
	}
	if (list_) {
		list_->kill(); // a newer card wins: the old helper's thread sends nothing more
	}
	cardFolder_ = msg.folder();
	auto child = std::make_shared<Child>();
	std::vector<std::string> args = {"list", "--card", cardFolder_};
	if (!config_.cardCacheDir.empty()) {
		args.insert(args.end(), {"--card-cache", config_.cardCacheDir});
	}
	args.insert(args.end(), config_.listExtraArgs.begin(), config_.listExtraArgs.end());
	std::string error;
	if (!spawnChild(config_.binary, args, &child->pid, &child->fd, &error)) {
		list_.reset();
		sender.send(cardError(error));
		startQueuedLocked(sender);
		return;
	}
	list_ = child;
	threads_.emplace_back([this, child, s = &sender] { runList(child, s); });
}

void PiecesHandler::runList(std::shared_ptr<Child> child, MessageSender* sender) {
	proto::FromEngine catalog;
	proto::FromEngine genres;
	std::string error;
	// The helper sends nothing while it boots and reads the genres: give it longer than a worker's chunk.
	const ReadEnd end = readFrames(child->fd, config_.stallTimeout * 3, [&](proto::FromEngine& m) {
		if (m.has_card_status()) {
			if (m.card_status().has_error()) {
				error = m.card_status().error().text();
			}
			else if (m.card_status().has_progress() && !child->killed) {
				sender->send(m);
			}
		}
		else if (m.has_catalog()) {
			catalog = std::move(m);
		}
		else if (m.has_genres()) {
			genres = std::move(m);
		}
	});
	const bool stalled = end == ReadEnd::Stalled;
	if (stalled) {
		std::lock_guard<std::mutex> lock(mutex_);
		::kill(child->pid, SIGKILL);
	}
	::close(child->fd);
	waitExit(child->pid);

	std::lock_guard<std::mutex> lock(mutex_);
	const int status = reap(child->pid);
	child->pid = -1;
	if (!child->killed && !stopping_) {
		if (WIFEXITED(status) && WEXITSTATUS(status) == 0 && catalog.has_catalog() && genres.has_genres()) {
			proto::FromEngine ready;
			ready.mutable_card_status()->mutable_ready();
			sender->send(ready);
			sender->send(catalog);
			sender->send(genres);
			sender->send(templatesMessage());
		}
		else {
			sender->send(cardError(!error.empty() ? error
			                       : stalled      ? "the card helper stopped making progress"
			                                      : "the card helper " + describeExit(status)));
		}
	}
	if (list_ == child) {
		list_.reset();
	}
	startQueuedLocked(*sender); // renders held while the helper ran
	startRollLocked(*sender);
	finished_.push_back(std::this_thread::get_id());
}

void PiecesHandler::renderPiece(const proto::RenderPiece& msg, MessageSender& sender) {
	std::lock_guard<std::mutex> lock(mutex_);
	if (stopping_) {
		return;
	}
	auto same = [&](const std::shared_ptr<RenderJob>& j) { return j->id == msg.id(); };
	if (!msg.id().empty()
	    && (std::any_of(queue_.begin(), queue_.end(), same) || std::any_of(running_.begin(), running_.end(), same))) {
		sender.send(makeErrorReply("render_piece", "a render with id '" + msg.id() + "' is already running"));
		return;
	}
	auto job = std::make_shared<RenderJob>();
	job->id = msg.id();
	job->wavPath = msg.wav_path();
	job->recipe = msg.recipe();
	WorkerSetup setup{cardFolder_, config_.cardCacheDir, config_.workerExtraArgs};
	std::string error;
	if (!workerArgs(msg, setup, &job->args, &error)) {
		sender.send(renderFailedMessage(msg.id(), error, ""));
		return;
	}
	queue_.push_back(std::move(job));
	startQueuedLocked(sender);
}

void PiecesHandler::startQueuedLocked(MessageSender& sender) {
	// While the list helper builds the card image, a worker on the same card would wait on its build lock and send
	// nothing, and a long build would get it killed as a hang: renders wait for the helper to finish.
	while (!stopping_ && !list_ && running_.size() < config_.maxWorkers && !queue_.empty()) {
		std::shared_ptr<RenderJob> job = queue_.front();
		queue_.pop_front();
		std::string error;
		if (!spawnChild(config_.binary, job->args, &job->child.pid, &job->child.fd, &error)) {
			sender.send(renderFailedMessage(job->id, error, ""));
			continue;
		}
		running_.push_back(job);
		threads_.emplace_back([this, job, s = &sender] { runRender(job, s); });
	}
}

bool PiecesHandler::readWorker(Child& child, const std::function<void(proto::FromEngine&)>& onFrame) {
	const bool stalled = readFrames(child.fd, config_.stallTimeout, onFrame) == ReadEnd::Stalled;
	if (stalled) {
		std::lock_guard<std::mutex> lock(mutex_);
		::kill(child.pid, SIGKILL);
	}
	::close(child.fd);
	waitExit(child.pid);
	return stalled;
}

int PiecesHandler::reapWorkerLocked(Child& child) {
	const int status = reap(child.pid);
	child.pid = -1;
	return status;
}

void PiecesHandler::runRender(std::shared_ptr<RenderJob> job, MessageSender* sender) {
	proto::FromEngine terminal;
	const bool stalled = readWorker(job->child, [&](proto::FromEngine& m) {
		if (m.has_render_progress() && m.render_progress().id() == job->id) {
			std::lock_guard<std::mutex> lock(mutex_);
			if (!job->cancelled && !stopping_) {
				sender->send(m);
			}
		}
		else if ((m.has_render_done() && m.render_done().id() == job->id)
		         || (m.has_render_failed() && m.render_failed().id() == job->id)) {
			terminal = std::move(m);
			if (terminal.has_render_done()) {
				restoreXmlPicks(job->recipe, terminal.mutable_render_done());
			}
		}
	});

	std::lock_guard<std::mutex> lock(mutex_);
	const int status = reapWorkerLocked(job->child);
	::unlink((job->wavPath + ".part").c_str()); // the worker is gone: its .part file is never needed
	running_.remove(job);
	// A WAV is a Render only once its RenderDone is sent. A worker killed (cancelled, hung, shut down) or failed after
	// it renamed .part to the WAV leaves a file nobody owns: remove it too. Only a RenderDone passed on keeps it.
	const bool keep = !stopping_ && !job->cancelled && !stalled && terminal.has_render_done();
	if (!keep) {
		::unlink(job->wavPath.c_str());
	}
	if (!stopping_) {
		const auto failure =
		    workerFailure("render worker", job->cancelled, stalled,
		                  terminal.has_render_done() || terminal.has_render_failed(), status, config_.stallTimeout);
		sender->send(failure ? renderFailedMessage(job->id, failure->text, failure->freezeCode) : terminal);
		startQueuedLocked(*sender);
	}
	finished_.push_back(std::this_thread::get_id());
}

void PiecesHandler::cancelRender(const proto::CancelRender& msg, MessageSender& sender) {
	std::lock_guard<std::mutex> lock(mutex_);
	auto same = [&](const std::shared_ptr<RenderJob>& j) { return j->id == msg.id(); };
	if (auto it = std::find_if(queue_.begin(), queue_.end(), same); it != queue_.end()) {
		queue_.erase(it);
		sender.send(renderFailedMessage(msg.id(), "cancelled", ""));
		return;
	}
	if (auto it = std::find_if(running_.begin(), running_.end(), same); it != running_.end()) {
		(*it)->cancelled = true;
		(*it)->child.kill(); // its thread removes the files and reports once the worker is gone
		return;
	}
	// An unknown id: most likely a render whose RenderDone or RenderFailed crossed this CancelRender on the way (the
	// GUI cancels what it thinks is pending on every new Seed). Nothing to do and nothing to say.
}

void PiecesHandler::roll(const proto::Roll& msg, const std::string& baseXml, MessageSender& sender) {
	std::lock_guard<std::mutex> lock(mutex_);
	if (stopping_) {
		return;
	}
	// The newest Roll is the one the user wants (spec-v2 §10.5): the one before is cancelled.
	if (roll_) {
		roll_->cancelled = true;
		if (roll_->started) {
			roll_->child.kill(); // its thread reports "cancelled" once the worker is gone
		}
		else {
			removeFile(roll_->basePath);
			sender.send(rollFailedMessage(roll_->id, "cancelled", ""));
		}
		roll_.reset();
	}
	auto job = std::make_shared<RollJob>();
	job->id = msg.id();
	job->templateId = msg.template_id();
	job->rollNumber = msg.has_roll_number() ? msg.roll_number() : std::random_device{}();
	std::string error;
	// An area roll's base goes to the worker as a file, written once the Roll is known to be one it can run.
	if (msg.has_area() && !baseXml.empty() && rollRequestProblem(msg).empty() && !cardFolder_.empty()
	    && !writeTempFile("deluge-engine-roll-base", baseXml, &job->basePath, &error)) {
		sender.send(rollFailedMessage(msg.id(), "the sound's XML couldn't be passed on: " + error, ""));
		return;
	}
	RollWorkerSetup setup{{cardFolder_, config_.cardCacheDir, config_.rollExtraArgs}, job->basePath};
	if (!rollWorkerArgs(msg, job->rollNumber, setup, &job->args, &error)) {
		removeFile(job->basePath);
		sender.send(rollFailedMessage(msg.id(), error, ""));
		return;
	}
	roll_ = std::move(job);
	startRollLocked(sender);
}

void PiecesHandler::startRollLocked(MessageSender& sender) {
	// As renders: a worker on a card the list helper is building would wait on its lock and look hung.
	if (stopping_ || list_ || !roll_ || roll_->started) {
		return;
	}
	std::shared_ptr<RollJob> job = roll_;
	std::string error;
	if (!spawnChild(config_.binary, job->args, &job->child.pid, &job->child.fd, &error)) {
		roll_.reset();
		removeFile(job->basePath);
		sender.send(rollFailedMessage(job->id, error, ""));
		return;
	}
	job->started = true;
	threads_.emplace_back([this, job, s = &sender] { runRoll(job, s); });
}

void PiecesHandler::runRoll(std::shared_ptr<RollJob> job, MessageSender* sender) {
	proto::FromEngine terminal;
	const bool stalled = readWorker(job->child, [&](proto::FromEngine& m) {
		if ((m.has_roll_done() && m.roll_done().id() == job->id)
		    || (m.has_roll_failed() && m.roll_failed().id() == job->id)) {
			terminal = std::move(m);
		}
		// Heartbeats only show the worker is alive: never passed on.
	});
	removeFile(job->basePath); // the worker is gone: its base is never needed

	std::lock_guard<std::mutex> lock(mutex_);
	const int status = reapWorkerLocked(job->child);
	if (roll_ == job) {
		roll_.reset();
	}
	if (!stopping_) {
		const auto failure =
		    workerFailure("roll worker", job->cancelled, stalled,
		                  terminal.has_roll_done() || terminal.has_roll_failed(), status, config_.stallTimeout);
		sender->send(failure ? rollFailedMessage(job->id, failure->text, failure->freezeCode) : terminal);
	}
	finished_.push_back(std::this_thread::get_id());
}

void PiecesHandler::joinFinished() {
	std::list<std::thread> done;
	{
		std::lock_guard<std::mutex> lock(mutex_);
		for (const std::thread::id& id : finished_) {
			auto it = std::find_if(threads_.begin(), threads_.end(), [&](const std::thread& t) { return t.get_id() == id; });
			if (it != threads_.end()) {
				done.splice(done.end(), threads_, it);
			}
		}
		finished_.clear();
	}
	for (std::thread& t : done) {
		t.join(); // it has finished, or is returning
	}
}

void PiecesHandler::onShutdown() {
	std::list<std::thread> threads;
	{
		std::lock_guard<std::mutex> lock(mutex_);
		stopping_ = true;
		queue_.clear();
		for (const std::shared_ptr<RenderJob>& job : running_) {
			job->child.kill();
		}
		if (list_) {
			list_->kill();
		}
		if (roll_ && roll_->started) {
			roll_->child.kill(); // its thread removes the base file
		}
		else if (roll_) {
			removeFile(roll_->basePath);
		}
		roll_.reset();
		// With stopping_ set, no thread starts another: the list is complete.
		threads.swap(threads_);
		finished_.clear();
	}
	for (std::thread& t : threads) {
		t.join();
	}
}

} // namespace deluge::engine::server
