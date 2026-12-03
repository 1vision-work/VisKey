// SPDX-License-Identifier: BSD-3-Clause
// Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
// VisKey for Windows - pure logic of the update check: SemVer parsing and precedence, picking the newest
// release from the GitHub reply, the 24 h throttle of the automatic check and the "notify once
// per version" rule. No Windows headers, so windows/tests/test_update_policy.cpp can build it on
// any host.
#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace vk {
namespace update {

constexpr int64_t kAutoCheckIntervalSec = 24 * 60 * 60;  // at most one automatic check per day

// Registry value (under HKCU, Software\VisKey) holding the last announced version. Builds before
// the SemVer fix stored it as kLegacyLastNotifiedValue with the pre-release suffix cut off
// ("1.1.0" for 1.1.0-beta.6). Under SemVer that ranks above every 1.1.0 beta, so it would
// advertise a phantom "1.1.0" to a beta user and mute the alerts for later betas. Such a value
// cannot be told apart from a real 1.1.0, so the legacy value is ignored (and deleted on the next
// save): the worst case is one repeated notice.
constexpr const wchar_t* kLastNotifiedValue = L"LastNotifiedVersion2";
constexpr const wchar_t* kLegacyLastNotifiedValue = L"LastNotifiedVersion";

// A release version in SemVer 2.0 form: "1.2.3", "1.2.3-beta.5", "v1.2.3+build.7". A leading
// "v"/"V" and surrounding spaces are ignored; "1" and "1.2" read as "1.0.0" / "1.2.0". Numbers are
// kept as digit strings, so arbitrarily long ones compare correctly. Same rules as macOS
// (macos/ui/VKUpdatePolicy.hpp) and Linux (viskey_settings_model.py).
struct Version {
    std::string core[3];           // major, minor, patch (digits, no leading zeros)
    std::vector<std::string> pre;  // pre-release identifiers; empty for a normal release
};

namespace detail {
inline bool IsDigits(const std::string& s) {
    if (s.empty()) return false;
    for (char c : s)
        if (c < '0' || c > '9') return false;
    return true;
}
inline bool IsIdent(const std::string& s) {
    if (s.empty()) return false;
    for (char c : s)
        if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '-')) return false;
    return true;
}
inline std::string StripZeros(const std::string& s) {
    size_t i = 0;
    while (i + 1 < s.size() && s[i] == '0') ++i;
    return s.substr(i);
}
inline int CompareNumeric(const std::string& a, const std::string& b) {  // both IsDigits
    std::string x = StripZeros(a), y = StripZeros(b);
    if (x.size() != y.size()) return x.size() < y.size() ? -1 : 1;
    return x == y ? 0 : (x < y ? -1 : 1);
}
inline std::vector<std::string> Split(const std::string& s, char sep) {
    std::vector<std::string> out;
    size_t start = 0;
    for (;;) {
        size_t at = s.find(sep, start);
        out.push_back(s.substr(start, at == std::string::npos ? std::string::npos : at - start));
        if (at == std::string::npos) return out;
        start = at + 1;
    }
}
}  // namespace detail

// False if text is not a version ("nightly", "1.2.3.4", "1.0-", non-ASCII...).
inline bool ParseVersion(const std::wstring& text, Version& out) {
    std::string s;
    for (wchar_t c : text) {
        if (c > 0x7e) return false;
        s.push_back((char)c);
    }
    size_t b = s.find_first_not_of(" \t\r\n"), e = s.find_last_not_of(" \t\r\n");
    if (b == std::string::npos) return false;
    s = s.substr(b, e - b + 1);
    if (s[0] == 'v' || s[0] == 'V') s.erase(0, 1);
    size_t plus = s.find('+');
    if (plus != std::string::npos) {  // build metadata: validated, then ignored
        for (const std::string& id : detail::Split(s.substr(plus + 1), '.'))
            if (!detail::IsIdent(id)) return false;
        s.erase(plus);
    }
    Version v;
    size_t dash = s.find('-');
    if (dash != std::string::npos) {
        for (const std::string& id : detail::Split(s.substr(dash + 1), '.')) {
            if (!detail::IsIdent(id)) return false;
            v.pre.push_back(detail::IsDigits(id) ? detail::StripZeros(id) : id);
        }
        s.erase(dash);
    }
    std::vector<std::string> parts = detail::Split(s, '.');
    if (parts.size() > 3) return false;
    for (size_t i = 0; i < 3; ++i) {
        if (i >= parts.size()) {
            v.core[i] = "0";
        } else {
            if (!detail::IsDigits(parts[i])) return false;
            v.core[i] = detail::StripZeros(parts[i]);
        }
    }
    out = v;
    return true;
}

// SemVer 2.0 precedence: <0, 0 or >0. 1.1.0-beta.5 < 1.1.0-beta.10 < 1.1.0-rc.1 < 1.1.0 < 1.1.1.
inline int CompareVersion(const Version& a, const Version& b) {
    for (int i = 0; i < 3; ++i) {
        int c = detail::CompareNumeric(a.core[i], b.core[i]);
        if (c) return c;
    }
    if (a.pre.empty() || b.pre.empty()) return a.pre.empty() == b.pre.empty() ? 0 : (a.pre.empty() ? 1 : -1);
    for (size_t i = 0; i < a.pre.size() && i < b.pre.size(); ++i) {
        const std::string &x = a.pre[i], &y = b.pre[i];
        bool nx = detail::IsDigits(x), ny = detail::IsDigits(y);
        int c = (nx && ny) ? detail::CompareNumeric(x, y) : (nx != ny ? (nx ? -1 : 1) : x.compare(y));
        if (c) return c < 0 ? -1 : 1;
    }
    if (a.pre.size() == b.pre.size()) return 0;
    return a.pre.size() < b.pre.size() ? -1 : 1;
}

// True if version string a is strictly newer than b (an unparsable b counts as older than anything).
inline bool IsNewer(const std::wstring& a, const std::wstring& b) {
    Version va, vb;
    if (!ParseVersion(a, va)) return false;
    if (!ParseVersion(b, vb)) return true;
    return CompareVersion(va, vb) > 0;
}

// Canonical text: "1.2.0", "1.2.0-beta.5" (no "v", no build metadata).
inline std::wstring FormatVersion(const Version& v) {
    std::string s = v.core[0] + "." + v.core[1] + "." + v.core[2];
    for (size_t i = 0; i < v.pre.size(); ++i) s += (i ? "." : "-") + v.pre[i];
    return std::wstring(s.begin(), s.end());
}

// Highest-precedence non-draft release in the body of GET /repos/.../releases (a JSON array). API order is not
// trusted. Pre-releases count (VisKey publishes its builds as GitHub pre-releases).
// A tiny scanner, not a JSON parser: it walks the top-level array, tracking strings and nesting,
// and reads only the "tag_name" and "draft" keys of each release object (nested objects such as
// "author" or "assets" are skipped). Returns false if no non-draft tag parses as a version.
inline bool PickLatestRelease(const std::string& body, std::wstring& tag, std::wstring& latest) {
    size_t first = body.find_first_not_of(" \t\r\n");
    if (first == std::string::npos || body[first] != '[') return false;  // must be the release array
    bool found = false;
    Version best;
    int depth = 0;
    std::string key, str, curTag;
    bool inStr = false, esc = false, afterColon = false, isDraft = false, haveTag = false;
    for (size_t i = 0; i < body.size(); ++i) {
        char c = body[i];
        if (inStr) {
            if (esc) {
                esc = false;
                str.push_back(c);
            } else if (c == '\\') {
                esc = true;
            } else if (c == '"') {
                inStr = false;
                if (depth == 2) {
                    if (afterColon) {
                        if (key == "tag_name") {
                            curTag = str;
                            haveTag = true;
                        }
                        afterColon = false;
                    } else {
                        key = str;
                    }
                }
            } else {
                str.push_back(c);
            }
            continue;
        }
        switch (c) {
        case '"':
            inStr = true;
            str.clear();
            break;
        case '{':
        case '[':
            if (++depth == 2 && c == '{') {
                isDraft = haveTag = afterColon = false;
                curTag.clear();
            }
            afterColon = depth == 2 ? afterColon : false;
            break;
        case '}':
        case ']':
            if (depth == 2 && c == '}' && haveTag && !isDraft) {
                std::wstring t(curTag.begin(), curTag.end());
                Version v;
                if (ParseVersion(t, v) && (!found || CompareVersion(v, best) > 0)) {
                    best = v;
                    tag = t;
                    found = true;
                }
            }
            if (depth > 0) --depth;
            if (depth == 2) afterColon = false;
            break;
        case ':':
            if (depth == 2) afterColon = true;
            break;
        case ',':
            if (depth == 2) afterColon = false;
            break;
        case 't':
            // Only the JSON literal true marks a draft (not "true" or 1), as on macOS and Linux.
            if (depth == 2 && afterColon && key == "draft" && body.compare(i, 4, "true") == 0) isDraft = true;
            break;
        default:
            break;
        }
    }
    if (!found) return false;
    latest = FormatVersion(best);
    return true;
}

// Automatic check: due when enabled and the last attempt (manual or automatic, successful or
// not) is at least 24 h old. lastAttempt == 0 means never. A last attempt far in the future
// (clock moved back by more than a day) is treated as stale so the check cannot stall forever;
// a smaller backwards jump just waits.
inline bool AutoCheckDue(bool enabled, int64_t now, int64_t lastAttempt) {
    if (!enabled || now <= 0) return false;
    if (lastAttempt <= 0) return true;
    if (lastAttempt > now + kAutoCheckIntervalSec) return true;
    return now - lastAttempt >= kAutoCheckIntervalSec;
}

// Tray balloon after an automatic check: only for a release newer than the running build and
// newer than the last version already announced.
inline bool ShouldNotify(const std::wstring& latest, const std::wstring& current, const std::wstring& lastNotified) {
    if (!IsNewer(latest, current)) return false;
    return lastNotified.empty() || IsNewer(latest, lastNotified);
}

// Version to advertise (nav dot, flyout line) when no check ran in this session yet: the last
// announced version, as long as it is still newer than the running build.
inline bool KnownNewerVersion(const std::wstring& lastNotified, const std::wstring& current) {
    return !lastNotified.empty() && IsNewer(lastNotified, current);
}

}  // namespace update
}  // namespace vk
