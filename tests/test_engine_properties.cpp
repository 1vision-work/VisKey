// SPDX-License-Identifier: BSD-3-Clause
// Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
// test_engine_properties.cpp
// Property test for Backspace inside a word (C++ engine):
//   type a word, delete back to a prefix of what is on screen, then type something else —
//   the result must equal typing that prefix's keys + the new keys from scratch.
// Words: every Telex word of tests/data/typing_regression.tsv. Words containing an escape
// (a doubled tone/modifier key such as "ss", "ww", "aaa") are skipped: an escaped word stays
// literal by design ("aaa\ba" -> "aa"). Deleting into a tone move (hoàng -> hòa) is skipped too,
// since the screen then is not a prefix of the word.
// Build: g++ -std=c++17 -O2 -Wall -Wextra tests/test_engine_properties.cpp -o test_engine_properties
#include "../core/viskey_engine.hpp"
#include <fstream>
#include <iostream>
#include <regex>
#include <set>
#include <sstream>

using namespace viskey;

static std::u32string apply(VisKeyEngine& e, std::u32string screen, const std::string& keys) {
    for (char c : keys) {
        KeyProcessResult r = (c == '\b') ? e.process_backspace() : e.process_key(c);
        if (r.handled) {
            for (int i = 0; i < r.backspaces && !screen.empty(); ++i) screen.pop_back();
            screen += utf8_to_u32(r.commit_text);
        } else if (c == '\b') {
            if (!screen.empty()) screen.pop_back();
        } else {
            screen.push_back(static_cast<unsigned char>(c));
        }
    }
    return screen;
}

static std::u32string fresh(const std::string& keys) {
    VisKeyEngine e;
    return apply(e, U"", keys);
}

int main(int argc, char** argv) {
    std::string path = argc > 1 ? argv[1] : "tests/data/typing_regression.tsv";
    std::ifstream in(path);
    if (!in) {
        std::cerr << "cannot open " << path << "\n";
        return 2;
    }
    std::set<std::string> words;
    std::string line;
    while (std::getline(in, line)) {
        if (line.empty() || line[0] == '#') continue;
        std::istringstream ss(line);
        std::string method, keys;
        std::getline(ss, method, '\t');
        std::getline(ss, keys, '\t');
        if (method != "telex" || keys.find('\\') != std::string::npos) continue;
        std::istringstream ws(keys);
        std::string w;
        while (ws >> w) words.insert(w);
    }
    const std::regex escape("ss|ff|rr|xx|jj|zz|ww|aaa|eee|ooo|ddd", std::regex::icase);
    const char* continuations[] = {"p", "n", "t", "a", "o", "s", "f", "j", "c", "w"};
    int trials = 0, failures = 0;
    for (const std::string& w : words) {
        bool alpha = true;
        for (char c : w) alpha = alpha && std::isalpha(static_cast<unsigned char>(c));
        if (!alpha || std::regex_search(w, escape)) continue;
        const std::u32string full = fresh(w);
        for (size_t a = 1; a < w.size(); ++a) {
            const std::string prefix = w.substr(0, a);
            const std::u32string shown = fresh(prefix);
            if (shown.size() >= full.size() || full.compare(0, shown.size(), shown) != 0) continue;
            for (const char* cont : continuations) {
                VisKeyEngine e;
                std::u32string screen = apply(e, U"", w);
                screen = apply(e, screen, std::string(full.size() - shown.size(), '\b'));
                if (screen != shown) continue;  // tone moved while deleting (hoàng -> hòa)
                screen = apply(e, screen, cont);
                const std::u32string want = fresh(prefix + cont);
                ++trials;
                if (screen != want) {
                    if (++failures <= 20) {
                        std::cout << "  " << w << " -> delete to '" << u32_to_utf8(shown) << "' + '" << cont
                                  << "': got '" << u32_to_utf8(screen) << "', fresh typing gives '"
                                  << u32_to_utf8(want) << "'\n";
                    }
                }
            }
        }
    }
    if (trials < 1000) {
        std::cout << "too few trials (" << trials << "), corpus not found?\n";
        return 1;
    }
    if (failures) {
        std::cout << "ENGINE PROPERTY TEST: " << failures << "/" << trials << " backspace trials FAILED\n";
        return 1;
    }
    std::cout << "ALL " << trials << " BACKSPACE-THEN-TYPE PROPERTY TRIALS PASSED (C++)\n";
    return 0;
}
