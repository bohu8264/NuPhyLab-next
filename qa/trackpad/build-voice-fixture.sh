#!/bin/zsh
set -eu
swiftc -swift-version 5 -parse-as-library native/trackpad/*.swift native/voice-input/*.swift \
   native/selection/{SpeechRecognitionPolicy,InputModifiers,InputBinding}.swift \
   native/pocket/{PocketSettings,PocketL10n,PocketConflictPolicy}.swift qa/trackpad/VoiceReceiver.swift -o "$1"
