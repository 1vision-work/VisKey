#!/bin/sh
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
# set_autocorrect.sh on|off — toggles the macOS text-substitution features that rewrite text
# typed through CGEvent injection (autocorrect, auto-capitalise, ". " on double space, text
# completion, smart quotes/dashes). Restarts the usual test apps so they pick it up.
v=$([ "$1" = on ] && echo true || echo false)
for k in NSAutomaticSpellingCorrectionEnabled NSAutomaticCapitalizationEnabled NSAutomaticPeriodSubstitutionEnabled \
         NSAutomaticTextCompletionEnabled NSAutomaticQuoteSubstitutionEnabled NSAutomaticDashSubstitutionEnabled \
         WebAutomaticSpellingCorrectionEnabled WebAutomaticTextReplacementEnabled NSAutomaticInlinePredictionEnabled; do
  defaults write -g $k -bool $v
done
for k in CorrectSpellingAutomatically SmartQuotes SmartDashes TextReplacement CheckSpellingWhileTyping; do
  defaults write com.apple.TextEdit $k -bool $v
done
killall TextEdit Notes Safari "Google Chrome" Terminal 2>/dev/null; sleep 1
