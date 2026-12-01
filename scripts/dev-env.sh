# Source me (bash or zsh): `source scripts/dev-env.sh`. Never rewrites any file except .build/.adk-toolchain.
# Selects full Xcode for this shell when the active developer dir lacks xcstringstool (String Catalog compiler).
if ! xcrun --find xcstringstool >/dev/null 2>&1; then
  for _adk_x in /Applications/Xcode.app /Applications/Xcode_26.3.app; do
    if [ -d "$_adk_x/Contents/Developer" ]; then
      export DEVELOPER_DIR="$_adk_x/Contents/Developer"
      if xcrun --find xcstringstool >/dev/null 2>&1; then break; fi
    fi
  done
  unset _adk_x
fi
if ! xcrun --find xcstringstool >/dev/null 2>&1; then
  echo "error: xcstringstool not found. Run: sudo xcode-select -s /Applications/Xcode.app/Contents/Developer" >&2
  echo "       (first launch: sudo xcodebuild -runFirstLaunch)" >&2
  return 1 2>/dev/null || exit 1
fi
# Warn (never delete) when .build was produced by another toolchain.
_adk_tc="$(xcrun --show-sdk-path) $(swift --version 2>/dev/null | head -1)"
if [ -f .build/.adk-toolchain ] && [ "$(cat .build/.adk-toolchain)" != "$_adk_tc" ]; then
  echo "warning: toolchain changed since the last build; if the build fails, run: rm -rf .build" >&2
fi
mkdir -p .build && printf '%s' "$_adk_tc" > .build/.adk-toolchain
unset _adk_tc
