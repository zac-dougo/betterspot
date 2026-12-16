#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build
node --test probe/playback.test.mjs
swiftc -target "$(uname -m)-apple-macosx13.0" mac/SpotifyAPI.swift mac/tests/SpotifyAPITests.swift -o .build/api-tests
.build/api-tests
swiftc -target "$(uname -m)-apple-macosx13.0" mac/SpotifyAPI.swift mac/Library.swift mac/LibraryCache.swift mac/LibraryStore.swift mac/PlayOrder.swift mac/tests/WorkspaceTests.swift -o .build/workspace-tests
.build/workspace-tests
swiftc -target "$(uname -m)-apple-macosx13.0" mac/LibraryCache.swift mac/tests/LibraryCacheTests.swift -o .build/cache-tests
.build/cache-tests
swiftc -target "$(uname -m)-apple-macosx13.0" mac/Keychain.swift mac/tests/KeychainTests.swift -o .build/keychain-tests
.build/keychain-tests
swiftc -target "$(uname -m)-apple-macosx13.0" mac/Keychain.swift mac/Loopback.swift mac/SpotifyAuth.swift mac/tests/SpotifyAuthTests.swift -o .build/auth-tests
.build/auth-tests
swiftc -target "$(uname -m)-apple-macosx13.0" mac/{Session,Library,LibraryCache,LibraryStore,PlayOrder,SpotifyAPI,Keychain,Loopback,SpotifyAuth,SpacebarPlayback}.swift mac/tests/SpacebarPlaybackTests.swift -o .build/spacebar-tests
.build/spacebar-tests
