// SPDX-License-Identifier: BSD-3-Clause
// Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
// vksim.cpp — replays harness key tokens through the real C++ engine exactly the way
// macos/VisKeyApp.mm drives it, against an in-memory "screen" (text + caret), so in-app
// output can be compared with what the engine alone would produce.
// Build: clang++ -std=c++17 -O2 vksim.cpp -o vksim
// Usage: vksim <telex|vni> [norestore] [modern] < cases.tsv   (id \t keys \t expected)  -> id \t sim
//   norestore / modern: the engine settings VisKey runs with (autoRestoreEnglish off, modernOrthography
//   on), as set by run_matrix.py --config.
#include "../../core/viskey_engine.hpp"
#include <iostream>
#include <sstream>

int main(int argc, char **argv) {
    std::string im = argc > 1 ? argv[1] : "telex";
    bool restore = true, modern = false;
    for (int a = 2; a < argc; ++a) {
        std::string opt = argv[a];
        if (opt == "norestore") restore = false;
        else if (opt == "modern") modern = true;
        else { std::cerr << "unknown option " << opt << "\n"; return 2; }
    }
    std::string line;
    while (std::getline(std::cin, line)) {
        if (line.empty() || line[0] == '#') continue;
        std::istringstream ss(line);
        std::string id, keys;
        std::getline(ss, id, '\t');
        std::getline(ss, keys, '\t');
        viskey::EngineConfig cfg;
        cfg.input_method = im;
        cfg.auto_restore_english = restore;
        cfg.modern_orthography = modern;
        cfg.macros["chxh"] = "Cộng hòa xã hội chủ nghĩa Việt Nam";
        viskey::VisKeyEngine eng(cfg);
        std::u32string screen;
        size_t caret = 0;
        bool vi = true;  // {CTRL+SPACE} = VisKey's default VI/EN hotkey
        auto apply = [&](int bs, const std::string &commit) {
            for (int i = 0; i < bs && caret > 0; ++i) { screen.erase(caret - 1, 1); caret--; }
            auto u = viskey::utf8_to_u32(commit);
            screen.insert(caret, u); caret += u.size();
        };
        for (size_t i = 0; i < keys.size(); ++i) {
            char c = keys[i];
            if (c == '{') {
                size_t e = keys.find('}', i);
                std::string t = keys.substr(i + 1, e - i - 1);
                i = e;
                if (t == "BS" || t.rfind("BSREP:", 0) == 0) {
                    int n = t == "BS" ? 1 : 1 + std::stoi(t.substr(6));
                    for (int k = 0; k < n; ++k) {
                        auto r = vi ? eng.process_backspace() : viskey::KeyProcessResult{};
                        if (r.handled) apply(r.backspaces, r.commit_text);
                        else if (caret > 0) { screen.erase(caret - 1, 1); caret--; }
                    }
                } else if (t == "CTRL+SPACE") { vi = !vi; eng.reset(); }
                else if (t == "SPACE") {
                    auto r = vi ? eng.process_key(' ') : viskey::KeyProcessResult{};
                    if (r.handled) apply(r.backspaces, r.commit_text); else apply(0, " ");
                } else if (t == "ENTER") { eng.reset(); apply(0, "\n"); }
                else if (t == "LEFT") { eng.reset(); if (caret > 0) caret--; }
                else if (t == "RIGHT") { eng.reset(); if (caret < screen.size()) caret++; }
                else if (t == "HOME") { eng.reset(); caret = 0; }
                else if (t == "END" || t == "CLICK") { eng.reset(); caret = screen.size(); }
                else if (t == "SHIFTDOWN" || t == "SHIFTUP" || t == "AXINFO" || t.rfind("SLEEP:", 0) == 0 ||
                         t.rfind("KU:", 0) == 0) {}
                else if (t.rfind("KD:", 0) == 0 && t.size() == 4) {  // a key going down = that key typed
                    auto r = vi ? eng.process_key(t[3]) : viskey::KeyProcessResult{};
                    if (r.handled) apply(r.backspaces, r.commit_text); else apply(0, std::string(1, t[3]));
                }
                // Text replaced / focus moved without a key VisKey sees: the intended behaviour is a
                // fresh word (AX cross-check, focus observer). AXFOCUS targets a field that the case
                // cleared beforehand, and that field is the one read back.
                else if (t.rfind("AXSET:", 0) == 0) { eng.reset(); screen = viskey::utf8_to_u32(t.substr(6)); caret = screen.size(); }
                else if (t.rfind("AXFOCUS:", 0) == 0) { eng.reset(); screen.clear(); caret = 0; }
                else { eng.reset(); }  // CMD+/CTRL+/ESC/TAB: engine reset, no text effect modelled
                continue;
            }
            auto r = vi ? eng.process_key(c) : viskey::KeyProcessResult{};
            if (r.handled) apply(r.backspaces, r.commit_text); else apply(0, std::string(1, c));
        }
        { std::string o = viskey::u32_to_utf8(screen), esc; for (char ch : o) { if (ch == 0x0a) esc += "\\n"; else esc += ch; } std::cout << id << "\t" << esc << "\n"; }
    }
}
