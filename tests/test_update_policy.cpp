// SPDX-License-Identifier: BSD-3-Clause
// Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
// Unit tests for the automatic update check policy (macos/ui/VKUpdatePolicy.hpp).

#include "../macos/ui/VKUpdatePolicy.hpp"
#include <iostream>
#include <string>
#include <vector>

using namespace vkupdate;

static int failures = 0;

static void check(bool ok, const char *what) {
    if (!ok) {
        std::cerr << "FAIL: " << what << "\n";
        failures++;
    }
}

// ---- Version precedence (SemVer 2.0). Same tables as windows/tests/test_update_policy.cpp and
// tests/test_linux_update_check.py: keep the three in sync.
struct CompareCase { const char *a, *b; int expected; };
static const CompareCase kCompareCases[] = {
    {"1.1.0-beta.5", "1.1.0-beta.6", -1},
    {"1.1.0-beta.6", "1.1.0-rc.1", -1},
    {"1.1.0-rc.1", "1.1.0", -1},
    {"1.1.0", "1.1.1", -1},
    {"1.1.0-beta.9", "1.1.0-beta.10", -1},
    {"1.1.0-alpha", "1.1.0-alpha.1", -1},
    {"1.1.0-alpha.1", "1.1.0-alpha.beta", -1},
    {"1.1.0-alpha.beta", "1.1.0-beta", -1},
    {"1.1.0-beta", "1.1.0-beta.2", -1},
    {"1.1.0-RC.1", "1.1.0-rc.1", -1},
    {"1.0.0-beta.99999999999999999998", "1.0.0-beta.99999999999999999999", -1},
    {"1.9.9", "1.10.0", -1},
    {"1.99.99", "2.0.0", -1},
    {"0.9.9", "1.0.0-rc.1", -1},
    {"v1.1.0-beta.6", "1.1.0-beta.6", 0},
    {"V1.1.0", "1.1.0", 0},
    {"1.1.0+build.5", "1.1.0+build.9", 0},
    {"1.1.0-beta.6+exp.sha.5114f85", "1.1.0-beta.6", 0},
    {"1.0", "1.0.0", 0},
    {"1.0.0-beta.01", "1.0.0-beta.1", 0},
};

struct ParseCase { const char *text, *canonical; };  // canonical == nullptr: not a version
static const ParseCase kParseCases[] = {
    {"v1.2.3", "1.2.3"},
    {"1.2", "1.2.0"},
    {"V2", "2.0.0"},
    {" 1.1.0-beta.5 ", "1.1.0-beta.5"},
    {"1.1.0-rc.1+build.7", "1.1.0-rc.1"},
    {"1.1.0+b", "1.1.0"},
    {"v1.2.0-rc1", "1.2.0-rc1"},
    {"", nullptr},
    {"v", nullptr},
    {"nightly", nullptr},
    {"latest", nullptr},
    {"1.2.3.4", nullptr},
    {"1.x", nullptr},
    {"1.0-", nullptr},
    {"1.0.0-beta..1", nullptr},
    {"1.0.0+", nullptr},
};

struct PickCase { std::vector<std::string> tags; const char *expected; };  // non-draft tags, in API order
static const PickCase kPickCases[] = {
    {{"v1.1.0-beta.5", "v1.1.0-beta.6"}, "v1.1.0-beta.6"},  // API order is not trusted
    {{"v1.1.0-beta.10", "v1.1.0-beta.9"}, "v1.1.0-beta.10"},
    {{"v1.1.0-rc.1", "v1.1.0", "v1.1.0-beta.6"}, "v1.1.0"},
    {{"nightly", "v1.0.0"}, "v1.0.0"},
    {{"nightly"}, nullptr},
    {{}, nullptr},
};

static int Sign(int x) { return (x > 0) - (x < 0); }

static void TestVersionTables() {
    for (const CompareCase &c : kCompareCases) {
        Version a, b;
        std::string what = std::string(c.a) + " vs " + c.b;
        check(ParseVersion(c.a, a) && ParseVersion(c.b, b), ("parse " + what).c_str());
        check(Sign(CompareVersions(a, b)) == c.expected, ("compare " + what).c_str());
        check(Sign(CompareVersions(b, a)) == -c.expected, ("compare reversed " + what).c_str());
        check(IsNewerVersion(c.a, c.b) == (c.expected > 0), ("newer " + what).c_str());
    }
    for (const ParseCase &c : kParseCases) {
        Version v;
        bool ok = ParseVersion(c.text, v);
        std::string what = std::string("parse \"") + c.text + "\"";
        check(ok == (c.canonical != nullptr), what.c_str());
        if (ok && c.canonical) check(FormatVersion(v) == c.canonical, (what + " format").c_str());
    }
    for (const PickCase &c : kPickCases) {
        int i = PickLatestTag(c.tags);
        std::string what = std::string("pick -> ") + (c.expected ? c.expected : "none");
        if (!c.expected) check(i < 0, what.c_str());
        else check(i >= 0 && c.tags[(size_t)i] == c.expected, what.c_str());
    }
    // The bug this fixes: a beta user must hear about the next beta, and an unparsable current
    // version counts as older than any release.
    check(IsNewerVersion("1.1.0-beta.6", "1.1.0-beta.5"), "beta.6 is newer than beta.5");
    check(!IsNewerVersion("1.1.0-beta.6", "1.1.0"), "a beta is not newer than its release");
    check(IsNewerVersion("1.0.0", "garbage"), "unparsable current -> any release is newer");
    check(!IsNewerVersion("garbage", "1.0.0"), "unparsable latest is never newer");
}

int main() {
    TestVersionTables();
    const double day = kMinCheckInterval;
    const double now = 1792396800.0;  // 2026-10-19 00:00 UTC

    // 24 h throttle
    check(day == 86400.0, "interval is 24 hours");
    check(ShouldAutoCheck(true, now, 0.0), "never checked -> check");
    check(ShouldAutoCheck(true, now, -5.0), "invalid stamp -> check");
    check(!ShouldAutoCheck(false, now, 0.0), "disabled -> never check");
    check(!ShouldAutoCheck(false, now, now - 10 * day), "disabled -> never check, even when overdue");
    check(!ShouldAutoCheck(true, now, now), "just checked -> wait");
    check(!ShouldAutoCheck(true, now, now - 60.0), "1 minute ago -> wait");
    check(!ShouldAutoCheck(true, now, now - 3 * 3600.0), "3 hours ago (timer tick) -> wait");
    check(!ShouldAutoCheck(true, now, now - day + 1.0), "1 second short of 24 h -> wait");
    check(ShouldAutoCheck(true, now, now - day), "exactly 24 h -> check");
    check(ShouldAutoCheck(true, now, now - 3 * day), "3 days ago -> check");
    check(!ShouldAutoCheck(true, now, now + 3600.0), "small clock skew backwards -> wait");
    check(!ShouldAutoCheck(true, now, now + day - 1.0), "stamp < 24 h in the future -> wait");
    check(ShouldAutoCheck(true, now, now + day), "clock set back by >= 24 h -> check once");
    check(ShouldAutoCheck(true, now, now + 365 * day), "clock set back by a year -> check once");

    // Simulated timer: ticks every 3 h for 3 days; at most one attempt per 24 h.
    double last = now - 3600.0;  // checked one hour before "now"
    int attempts = 0;
    double prev = last;
    bool spacingOk = true;
    for (double t = now; t <= now + 3 * day; t += 3 * 3600.0) {
        if (ShouldAutoCheck(true, t, last)) {
            if (t - prev < day) spacingOk = false;
            prev = t;
            last = t;
            attempts++;
        }
    }
    check(attempts == 3, "3 attempts in 3 days of 3-hourly ticks");
    check(spacingOk, "attempts are at least 24 h apart");

    // Notify once per version
    check(ShouldNotify(true, "1.1.0", ""), "first newer version -> notify");
    check(!ShouldNotify(true, "1.1.0", "1.1.0"), "same version already notified -> silent");
    check(ShouldNotify(true, "1.2.0", "1.1.0"), "another newer version -> notify again");
    check(!ShouldNotify(false, "1.1.0", ""), "not newer -> silent");
    check(!ShouldNotify(false, "1.0.0", "0.9.0"), "current version -> silent");
    check(!ShouldNotify(true, "", ""), "empty version -> silent");

    // Simulated sequence of automatic checks returning the same release
    std::string lastNotified;
    int notices = 0;
    const char *found[] = {"1.1.0", "1.1.0", "1.1.0", "1.2.0", "1.2.0"};
    for (const char *v : found) {
        if (ShouldNotify(true, v, lastNotified)) {
            notices++;
            lastNotified = v;
        }
    }
    check(notices == 2, "two distinct versions -> exactly two notices");
    check(lastNotified == "1.2.0", "last notified version persisted");

    if (failures) {
        std::cerr << failures << " update policy test(s) failed\n";
        return 1;
    }
    std::cout << "Update policy tests passed.\n";
    return 0;
}
