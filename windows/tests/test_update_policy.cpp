// SPDX-License-Identifier: BSD-3-Clause
// Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
// Unit tests for windows/ui/update_policy.h (pure logic, builds on any host):
//   g++ -std=c++17 -Wall -Wextra windows/tests/test_update_policy.cpp -o test_update_policy
#include "../ui/update_policy.h"

#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

using namespace vk::update;

static int g_failed = 0, g_run = 0;

#define CHECK(cond)                                                    \
    do {                                                               \
        ++g_run;                                                       \
        if (!(cond)) {                                                 \
            ++g_failed;                                                \
            std::printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond); \
        }                                                              \
    } while (0)

// ---- Version precedence (SemVer 2.0). Same tables as tests/test_update_policy.cpp (macOS) and
// tests/test_linux_update_check.py: keep the three in sync.
struct CompareCase { const wchar_t *a, *b; int expected; };
static const CompareCase kCompareCases[] = {
    {L"1.1.0-beta.5", L"1.1.0-beta.6", -1},
    {L"1.1.0-beta.6", L"1.1.0-rc.1", -1},
    {L"1.1.0-rc.1", L"1.1.0", -1},
    {L"1.1.0", L"1.1.1", -1},
    {L"1.1.0-beta.9", L"1.1.0-beta.10", -1},
    {L"1.1.0-alpha", L"1.1.0-alpha.1", -1},
    {L"1.1.0-alpha.1", L"1.1.0-alpha.beta", -1},
    {L"1.1.0-alpha.beta", L"1.1.0-beta", -1},
    {L"1.1.0-beta", L"1.1.0-beta.2", -1},
    {L"1.1.0-RC.1", L"1.1.0-rc.1", -1},
    {L"1.0.0-beta.99999999999999999998", L"1.0.0-beta.99999999999999999999", -1},
    {L"1.9.9", L"1.10.0", -1},
    {L"1.99.99", L"2.0.0", -1},
    {L"0.9.9", L"1.0.0-rc.1", -1},
    {L"v1.1.0-beta.6", L"1.1.0-beta.6", 0},
    {L"V1.1.0", L"1.1.0", 0},
    {L"1.1.0+build.5", L"1.1.0+build.9", 0},
    {L"1.1.0-beta.6+exp.sha.5114f85", L"1.1.0-beta.6", 0},
    {L"1.0", L"1.0.0", 0},
    {L"1.0.0-beta.01", L"1.0.0-beta.1", 0},
};

struct ParseCase { const wchar_t *text, *canonical; };  // canonical == nullptr: not a version
static const ParseCase kParseCases[] = {
    {L"v1.2.3", L"1.2.3"},
    {L"1.2", L"1.2.0"},
    {L"V2", L"2.0.0"},
    {L" 1.1.0-beta.5 ", L"1.1.0-beta.5"},
    {L"1.1.0-rc.1+build.7", L"1.1.0-rc.1"},
    {L"1.1.0+b", L"1.1.0"},
    {L"v1.2.0-rc1", L"1.2.0-rc1"},
    {L"", nullptr},
    {L"v", nullptr},
    {L"nightly", nullptr},
    {L"latest", nullptr},
    {L"1.2.3.4", nullptr},
    {L"1.x", nullptr},
    {L"1.0-", nullptr},
    {L"1.0.0-beta..1", nullptr},
    {L"1.0.0+", nullptr},
};

struct PickCase { std::vector<std::string> tags; const char* expected; };  // non-draft tags, in API order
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
    for (const CompareCase& c : kCompareCases) {
        Version a, b;
        CHECK(ParseVersion(c.a, a) && ParseVersion(c.b, b));
        CHECK(Sign(CompareVersion(a, b)) == c.expected);
        CHECK(Sign(CompareVersion(b, a)) == -c.expected);
        CHECK(IsNewer(c.a, c.b) == (c.expected > 0));
    }
    for (const ParseCase& c : kParseCases) {
        Version v;
        bool ok = ParseVersion(c.text, v);
        CHECK(ok == (c.canonical != nullptr));
        if (ok && c.canonical) CHECK(FormatVersion(v) == c.canonical);
    }
    for (const PickCase& c : kPickCases) {
        std::string body = "[";
        for (size_t i = 0; i < c.tags.size(); ++i) body += (i ? "," : "") + std::string("{\"tag_name\":\"") + c.tags[i] + "\"}";
        body += "]";
        std::wstring tag, latest;
        bool ok = PickLatestRelease(body, tag, latest);
        CHECK(ok == (c.expected != nullptr));
        if (ok && c.expected) CHECK(tag == std::wstring(c.expected, c.expected + std::strlen(c.expected)));
    }
    // The bug this fixes: a beta user must hear about the next beta.
    CHECK(IsNewer(L"1.1.0-beta.6", L"1.1.0-beta.5"));
    CHECK(!IsNewer(L"1.1.0-beta.6", L"1.1.0"));
    CHECK(IsNewer(L"1.0.0", L""));   // unparsable current -> any release is newer
    CHECK(!IsNewer(L"", L"1.0.0"));
}

static void TestPickLatest() {
    std::wstring tag, latest;
    std::string body = "[{\"tag_name\": \"v1.0.0\"},{\"tag_name\":\"v1.2.0-rc1\"},{\"tag_name\" : \"v1.1.5\"},{\"tag_name\":\"nightly\"}]";
    CHECK(PickLatestRelease(body, tag, latest));
    CHECK(tag == L"v1.2.0-rc1");  // pre-releases count
    CHECK(latest == L"1.2.0-rc1");  // and keep their suffix
    // Real GitHub shape: nested objects, a draft, escaped strings; the newest is listed last.
    body =
        "[{\"url\":\"x\",\"tag_name\":\"v9.0.0\",\"draft\":true,\"prerelease\":false},"
        " {\"tag_name\":\"v1.1.0-beta.5\",\"name\":\"say \\\"hi\\\" {\",\"draft\":false,"
        "  \"author\":{\"login\":\"a\",\"tag_name\":\"v8.0.0\"},\"assets\":[{\"name\":\"tag_name\"}]},"
        " {\"body\":\"}]\",\"tag_name\":\"v1.1.0-beta.6+build.3\",\"draft\": false ,\"prerelease\":true}]";
    CHECK(PickLatestRelease(body, tag, latest));
    CHECK(tag == L"v1.1.0-beta.6+build.3");
    CHECK(latest == L"1.1.0-beta.6");
    CHECK(PickLatestRelease("[{\"draft\":true,\"tag_name\":\"v2.0.0\"},{\"tag_name\":\"v1.0.0\"}]", tag, latest));
    CHECK(latest == L"1.0.0");  // "draft" before "tag_name" also counts
    tag.clear();
    CHECK(!PickLatestRelease("[]", tag, latest));
    CHECK(!PickLatestRelease("[{\"tag_name\":\"nightly\"}]", tag, latest));
    CHECK(!PickLatestRelease("[{\"tag_name\":\"v1.0.0\",\"draft\":true}]", tag, latest));
    CHECK(!PickLatestRelease("{\"tag_name\":", tag, latest));  // truncated reply
    CHECK(!PickLatestRelease("{\"message\":\"API rate limit exceeded\"}", tag, latest));
    // Only a top-level array is a release list, even if an object nests release-like data.
    CHECK(!PickLatestRelease("{\"items\":[{\"tag_name\":\"v1.0.0\"}]}", tag, latest));
    CHECK(!PickLatestRelease("x[{\"tag_name\":\"v1.0.0\"}]", tag, latest));
    CHECK(PickLatestRelease(" \n[{\"tag_name\":\"v1.0.0\"}]", tag, latest));
    // Only the JSON literal true marks a draft (same rule as macOS and Linux).
    CHECK(PickLatestRelease("[{\"tag_name\":\"v1.0.0\"},{\"tag_name\":\"v2.0.0\",\"draft\":\"true\"}]", tag, latest));
    CHECK(latest == L"2.0.0");
    CHECK(PickLatestRelease("[{\"tag_name\":\"v1.0.0\"},{\"tag_name\":\"v2.0.0\",\"draft\":1}]", tag, latest));
    CHECK(latest == L"2.0.0");
    CHECK(PickLatestRelease("[{\"tag_name\":\"v1.0.0\"},{\"tag_name\":\"v2.0.0\",\"draft\":false}]", tag, latest));
    CHECK(latest == L"2.0.0");
    CHECK(PickLatestRelease("[{\"tag_name\":\"v1.0.0\"},{\"tag_name\":\"v2.0.0\",\"draft\":true}]", tag, latest));
    CHECK(latest == L"1.0.0");
}

// Builds before the SemVer fix saved LastNotifiedVersion with the pre-release suffix cut off:
// a beta user who was told about 1.1.0-beta.6 has "1.1.0" stored.
static void TestLegacyNotifiedVersion() {
    const wchar_t* current = L"1.1.0-beta.6";
    const wchar_t* legacy = L"1.1.0";
    // The bug the migration avoids: (a) a phantom "1.1.0 available" until a check succeeds,
    // (b) the balloon for beta.7 is muted until 1.1.0 final.
    CHECK(KnownNewerVersion(legacy, current));
    CHECK(!ShouldNotify(L"1.1.0-beta.7", current, legacy));
    // So the value moved to a new registry name and the legacy one is never read.
    CHECK(std::wstring(kLastNotifiedValue) != kLegacyLastNotifiedValue);
    CHECK(std::wstring(kLegacyLastNotifiedValue) == L"LastNotifiedVersion");
    std::wstring migrated;  // what the store loads when only the legacy value exists
    CHECK(!KnownNewerVersion(migrated, current));               // (a) no phantom
    CHECK(ShouldNotify(L"1.1.0-beta.7", current, migrated));    // (b) beta.7 is announced
    migrated = L"1.1.0-beta.7";                                 // ...once
    CHECK(!ShouldNotify(L"1.1.0-beta.7", current, migrated));
    CHECK(KnownNewerVersion(migrated, current));
    CHECK(ShouldNotify(L"1.1.0", current, migrated));           // and 1.1.0 final later
}

static void TestAutoCheckDue() {
    const int64_t day = kAutoCheckIntervalSec;
    const int64_t now = 1792400000;  // Oct 2026
    CHECK(AutoCheckDue(true, now, 0));                 // never checked
    CHECK(!AutoCheckDue(false, now, 0));               // switch off
    CHECK(!AutoCheckDue(false, now, now - 10 * day));  // switch off, long ago
    CHECK(!AutoCheckDue(true, now, now));              // just checked
    CHECK(!AutoCheckDue(true, now, now - day + 1));    // 1 s short of 24 h
    CHECK(AutoCheckDue(true, now, now - day));         // exactly 24 h
    CHECK(AutoCheckDue(true, now, now - 3 * day));
    CHECK(!AutoCheckDue(true, now, now + 3600));       // clock moved back an hour: wait
    CHECK(AutoCheckDue(true, now, now + 2 * day));     // last attempt absurdly in the future
    CHECK(!AutoCheckDue(true, 0, 0));                  // no clock
    // Startup + a timer every 3 h for 2 days: at most one check per 24 h.
    int64_t last = now - day;  // due at start
    int checks = 0;
    for (int64_t t = now; t < now + 2 * day; t += 3 * 3600) {
        if (AutoCheckDue(true, t, last)) {
            ++checks;
            CHECK(t - last >= day);
            last = t;
        }
    }
    CHECK(checks == 2);
}

static void TestNotifyOnce() {
    CHECK(ShouldNotify(L"1.1.0", L"1.0.0", L""));         // first newer release
    CHECK(!ShouldNotify(L"1.1.0", L"1.0.0", L"1.1.0"));   // already announced
    CHECK(ShouldNotify(L"1.2.0", L"1.0.0", L"1.1.0"));    // another newer release
    CHECK(!ShouldNotify(L"1.1.0", L"1.0.0", L"1.2.0"));   // older than what was announced
    CHECK(!ShouldNotify(L"1.0.0", L"1.0.0", L""));        // up to date
    CHECK(!ShouldNotify(L"0.9.0", L"1.0.0", L""));        // running a newer build
    // Simulate repeated automatic checks: one balloon per version.
    std::wstring notified;
    int balloons = 0;
    const wchar_t* seen[] = {L"1.0.0", L"1.1.0", L"1.1.0", L"1.1.0", L"1.2.0", L"1.2.0"};
    for (const wchar_t* latest : seen) {
        if (ShouldNotify(latest, L"1.0.0", notified)) {
            ++balloons;
            notified = latest;
        }
    }
    CHECK(balloons == 2);
    CHECK(KnownNewerVersion(L"1.2.0", L"1.0.0"));
    CHECK(!KnownNewerVersion(L"1.2.0", L"1.2.0"));  // user has updated
    CHECK(!KnownNewerVersion(L"", L"1.0.0"));
}

int main() {
    TestVersionTables();
    TestPickLatest();
    TestAutoCheckDue();
    TestNotifyOnce();
    TestLegacyNotifiedVersion();
    std::printf("%d checks, %d failed\n", g_run, g_failed);
    return g_failed ? 1 : 0;
}
