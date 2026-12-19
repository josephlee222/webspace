#include <catch2/catch_test_macros.hpp>

#include <filesystem>

#include "temp_dir.hpp"
#include "webspace/core/run_lock.hpp"

#ifndef _WIN32
#include <signal.h>
#include <sys/wait.h>
#include <unistd.h>
#endif

using namespace webspace::core;

TEST_CASE("a run lock keeps a second holder out until it lets go", "[run_lock]") {
    webspace::test::TempDir dir;
    std::filesystem::create_directories(dir.path);
    const auto marker = dir.path / "run-1.lock";
    CHECK_FALSE(run_lock_busy(marker));  // no file yet

    RunLock first;
    REQUIRE(first.acquire(marker));
    CHECK(first.held());
    CHECK(std::filesystem::exists(marker));

    RunLock second;  // same process, another open file: still excluded
    CHECK_FALSE(second.acquire(marker));
    CHECK_FALSE(second.held());
    CHECK(run_lock_busy(marker));

    first.release();
    CHECK_FALSE(first.held());
    CHECK_FALSE(run_lock_busy(marker));
    CHECK(second.acquire(marker));

    RunLock moved = std::move(second);
    CHECK(moved.held());
    CHECK(run_lock_busy(marker));
}

TEST_CASE("a run lock can't be taken in a folder that is missing", "[run_lock]") {
    webspace::test::TempDir dir;
    RunLock lock;
    CHECK_FALSE(lock.acquire(dir.path / "missing" / "run.lock"));
    CHECK_FALSE(lock.held());
}

#ifndef _WIN32
TEST_CASE("the OS lets go of a killed process's run lock", "[run_lock]") {
    webspace::test::TempDir dir;
    std::filesystem::create_directories(dir.path);
    const auto marker = dir.path / "run-2.lock";
    int ready[2];
    REQUIRE(::pipe(ready) == 0);
    const pid_t child = ::fork();
    REQUIRE(child >= 0);
    if (child == 0) {
        RunLock held;
        const char ok = held.acquire(marker) ? 1 : 0;
        (void)::write(ready[1], &ok, 1);
        for (;;) {
            ::pause();  // until killed
        }
    }
    char ok = 0;
    REQUIRE(::read(ready[0], &ok, 1) == 1);
    ::close(ready[0]);
    ::close(ready[1]);
    REQUIRE(ok == 1);
    CHECK(run_lock_busy(marker));

    ::kill(child, SIGKILL);
    int status = 0;
    ::waitpid(child, &status, 0);
    CHECK(std::filesystem::exists(marker));  // the marker stays...
    CHECK_FALSE(run_lock_busy(marker));      // ...but nobody holds it
}
#endif
