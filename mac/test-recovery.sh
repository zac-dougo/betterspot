#!/bin/bash
# Runs the real Mac session on port 8765 using a local fake player. Quit Betterspot first.
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build
testdir=$(mktemp -d .build/recovery.XXXXXX)
trap 'rm -rf "$testdir"' EXIT
cat > "$testdir/index.html" <<'HTML'
<!doctype html>
<script>
const page = sessionStorage.page = Number(sessionStorage.page || 0) + 1
let volume
window.control = async (action, value) => {
  if (action === 'volume') { volume = value; return true }
  if (action !== 'play') throw Error('Unexpected command')
  const attempt = sessionStorage.attempts = Number(sessionStorage.attempts || 0) + 1
  if (attempt % 2 === 1) {
    sessionStorage.batch = JSON.stringify(value)
    return 'deviceMissing'
  }
  if (volume !== 0.12 || page !== attempt / 2 + 1 || sessionStorage.batch !== JSON.stringify(value))
    throw Error('Expected the same queue and volume on a fresh page')
  return attempt === 2 ? true : 'deviceMissing'
}
window.webkit.messageHandlers.betterspot.postMessage({type:'ready'})
</script>
HTML
swiftc -target "$(uname -m)-apple-macosx13.0" mac/{Session,Library,LibraryCache,LibraryStore,PlayOrder,SpotifyAPI,Keychain,Loopback,SpotifyAuth}.swift mac/tests/PlaybackRecoveryTests.swift -o "$testdir/recovery-tests"
"$testdir/recovery-tests"
