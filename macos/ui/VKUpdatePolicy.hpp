// SPDX-License-Identifier: BSD-3-Clause
// Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
// VKUpdatePolicy.hpp — pure decision logic of the automatic update check (no Apple APIs, so it is
// unit-tested by tests/test_update_policy.cpp on every platform).

#pragma once

#include <cctype>
#include <cstddef>
#include <string>
#include <vector>

namespace vkupdate {

/// A release version in SemVer 2.0 form: "1.2.3", "1.2.3-beta.5", "v1.2.3+build.7".
/// A leading "v"/"V" and surrounding spaces are ignored; "1" and "1.2" are read as "1.0.0" and
/// "1.2.0". Numbers are kept as digit strings so arbitrarily long ones compare correctly.
struct Version {
    std::string core[3];            // major, minor, patch (digits, no leading zeros)
    std::vector<std::string> pre;   // pre-release identifiers; empty for a normal release
};

namespace detail {
inline bool IsDigits(const std::string &s) {
    if (s.empty()) return false;
    for (char c : s)
        if (c < '0' || c > '9') return false;
    return true;
}
inline std::string StripZeros(const std::string &s) {
    size_t i = 0;
    while (i + 1 < s.size() && s[i] == '0') ++i;
    return s.substr(i);
}
inline int CompareNumeric(const std::string &a, const std::string &b) {  // both IsDigits
    std::string x = StripZeros(a), y = StripZeros(b);
    if (x.size() != y.size()) return x.size() < y.size() ? -1 : 1;
    return x == y ? 0 : (x < y ? -1 : 1);
}
inline std::vector<std::string> Split(const std::string &s, char sep) {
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

/// Parses `text`; false if it is not a version (e.g. "nightly", "1.2.3.4", "1.0-").
inline bool ParseVersion(const std::string &text, Version &out) {
    size_t b = text.find_first_not_of(" \t\r\n"), e = text.find_last_not_of(" \t\r\n");
    if (b == std::string::npos) return false;
    std::string s = text.substr(b, e - b + 1);
    if (s[0] == 'v' || s[0] == 'V') s.erase(0, 1);
    size_t plus = s.find('+');
    if (plus != std::string::npos) {  // build metadata: validated, then ignored
        for (const std::string &id : detail::Split(s.substr(plus + 1), '.')) {
            if (id.empty()) return false;
            for (char c : id)
                if (!std::isalnum((unsigned char)c) && c != '-') return false;
        }
        s.erase(plus);
    }
    Version v;
    size_t dash = s.find('-');
    if (dash != std::string::npos) {
        for (const std::string &id : detail::Split(s.substr(dash + 1), '.')) {
            if (id.empty()) return false;
            for (char c : id)
                if (!std::isalnum((unsigned char)c) && c != '-') return false;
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

/// SemVer 2.0 precedence: <0, 0 or >0. 1.1.0-beta.5 < 1.1.0-beta.10 < 1.1.0-rc.1 < 1.1.0 < 1.1.1.
inline int CompareVersions(const Version &a, const Version &b) {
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

/// Canonical text: "1.2.0", "1.2.0-beta.5" (no "v", no build metadata).
inline std::string FormatVersion(const Version &v) {
    std::string s = v.core[0] + "." + v.core[1] + "." + v.core[2];
    for (size_t i = 0; i < v.pre.size(); ++i) s += (i ? "." : "-") + v.pre[i];
    return s;
}

/// True if `a` is a version with higher precedence than `b`; an unparsable `b` counts as older.
inline bool IsNewerVersion(const std::string &a, const std::string &b) {
    Version va, vb;
    if (!ParseVersion(a, va)) return false;
    if (!ParseVersion(b, vb)) return true;
    return CompareVersions(va, vb) > 0;
}

/// Index of the highest-precedence version among `tags` (the non-draft releases of the GitHub
/// reply), or -1 if none parses. API order is not trusted. On a precedence tie the first wins.
inline int PickLatestTag(const std::vector<std::string> &tags) {
    int best = -1;
    Version bestV;
    for (size_t i = 0; i < tags.size(); ++i) {
        Version v;
        if (!ParseVersion(tags[i], v)) continue;
        if (best < 0 || CompareVersions(v, bestV) > 0) {
            best = (int)i;
            bestV = v;
        }
    }
    return best;
}

/// Minimum time between two update checks (manual or automatic), in seconds.
constexpr double kMinCheckInterval = 24.0 * 60.0 * 60.0;

/// Should the automatic check run now?
/// `now` / `lastAttempt` are seconds since 1970; `lastAttempt <= 0` means "never checked".
/// Any attempt counts, whether it succeeded or failed. If the stored stamp lies more than a day in
/// the future (the clock was set back), it is treated as stale so checks do not stop forever.
inline bool ShouldAutoCheck(bool enabled, double now, double lastAttempt) {
    if (!enabled) return false;
    if (lastAttempt <= 0.0) return true;
    double elapsed = now - lastAttempt;
    if (elapsed >= kMinCheckInterval) return true;
    return elapsed <= -kMinCheckInterval;
}

/// Should a newer release found by the automatic check raise the (non-intrusive) notice?
/// At most once per version: `lastNotified` is the persisted version that was last announced.
inline bool ShouldNotify(bool newerThanCurrent, const std::string &latest, const std::string &lastNotified) {
    return newerThanCurrent && !latest.empty() && latest != lastNotified;
}

}  // namespace vkupdate
