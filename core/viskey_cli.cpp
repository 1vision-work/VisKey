// SPDX-License-Identifier: BSD-3-Clause
// Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
// viskey_cli.cpp
// Terminal simulator to test the VisKey engine directly, with any engine configuration.
//
//   viskey_cli [--vni] [--no-restore] [--modern] [--quick-telex] [--no-macros] [--owner] [--batch]
//
// --owner is the configuration seen on real installs that switched auto-restore off:
// --no-restore --modern. --batch prints only one result per input line (for scripts):
//   printf 'toools\n' | viskey_cli --no-restore --batch
// Interactive commands: q, :vni, :telex, :restore on|off, :modern on|off, :config.
#include "viskey_engine.hpp"
#include <cstring>
#include <iostream>
#include <string>

static void print_config(const viskey::EngineConfig& c) {
    std::cout << "-> input_method=" << c.input_method
              << " auto_restore_english=" << (c.auto_restore_english ? "on" : "off")
              << " modern_orthography=" << (c.modern_orthography ? "on" : "off")
              << " quick_telex=" << (c.quick_telex ? "on" : "off")
              << " macros=" << (c.enable_macros ? "on" : "off") << "\n";
}

int main(int argc, char** argv) {
    viskey::EngineConfig cfg;
    cfg.input_method = "telex";
    cfg.modern_orthography = false;
    cfg.auto_restore_english = true;
    cfg.enable_macros = true;
    bool batch = false;
    for (int i = 1; i < argc; ++i) {
        const char* a = argv[i];
        if (!std::strcmp(a, "--vni")) cfg.input_method = "vni";
        else if (!std::strcmp(a, "--no-restore")) cfg.auto_restore_english = false;
        else if (!std::strcmp(a, "--modern")) cfg.modern_orthography = true;
        else if (!std::strcmp(a, "--quick-telex")) cfg.quick_telex = true;
        else if (!std::strcmp(a, "--no-macros")) cfg.enable_macros = false;
        else if (!std::strcmp(a, "--owner")) { cfg.auto_restore_english = false; cfg.modern_orthography = true; }
        else if (!std::strcmp(a, "--batch")) batch = true;
        else {
            std::cerr << "usage: viskey_cli [--vni] [--no-restore] [--modern] [--quick-telex] [--no-macros] [--owner] [--batch]\n";
            return 2;
        }
    }
    viskey::VisKeyEngine engine(cfg);

    if (!batch) {
        std::cout << "==============================================================\n";
        std::cout << "  VisKey Interactive CLI Simulator                            \n";
        std::cout << "  Nhap chuoi phim go (vi du: Tieengs Vieetj trreen window ):  \n";
        std::cout << "  Go 'q' de thoat, ':vni' / ':telex' de doi kieu go,          \n";
        std::cout << "  ':restore on|off', ':modern on|off', ':config'.             \n";
        std::cout << "==============================================================\n";
        print_config(engine.config());
    }

    std::string line;
    while ((batch || std::cout << "\n[Nhap phim thô] > ") && std::getline(std::cin, line)) {
        if (!batch) {
            if (line == "q" || line == ":q") break;
            if (line == ":vni" || line == ":telex") {
                engine.config().input_method = line.substr(1);
                engine.reset();
                print_config(engine.config());
                continue;
            }
            if (line == ":restore on" || line == ":restore off") {
                engine.config().auto_restore_english = line == ":restore on";
                engine.reset();
                print_config(engine.config());
                continue;
            }
            if (line == ":modern on" || line == ":modern off") {
                engine.config().modern_orthography = line == ":modern on";
                engine.reset();
                print_config(engine.config());
                continue;
            }
            if (line == ":config") {
                print_config(engine.config());
                continue;
            }
        }
        std::string out = engine.feed_sequence(line + " ");
        if (!out.empty() && out.back() == ' ') out.pop_back();
        if (batch) {
            std::cout << out << "\n";
            engine.reset();
        } else {
            std::cout << "[Ket qua VisKey] => " << out << "\n";
        }
    }
    return 0;
}
