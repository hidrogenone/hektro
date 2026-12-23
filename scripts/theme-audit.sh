#!/bin/bash
# Fails when something bypasses the theme system.
# A deliberate exception carries
# '// theme-audit: allow (reason)' on the same line.
set -euo pipefail
cd "$(dirname "$0")/.."
status=0

# Lines that are only a comment never count.
code_only() { grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' || true; }

# 1. Hard-coded colours: hex literals, Theme.rgb outside Theme.swift, named white/black/gray in every
#    spelling (NSColor.white, Color.black, `: Color = .white`, `x ? .white : .black`).
hits=$(grep -rnE 'Theme\.rgb\(|0x[0-9a-fA-F]{6}([0-9a-fA-F]{2})?\b|#[0-9a-fA-F]{6}([0-9a-fA-F]{2})?"|NSColor\.(white|black|gray|red|green|blue|yellow|orange|purple)\b|NSColor\((srgbRed|calibratedRed|deviceRed|red|white|calibratedWhite|deviceWhite):|Color\((red|white):|Color\.(white|black|gray)\b|[(:,=?] *\.(white|black|gray)\b' HidroVibe --include='*.swift' \
  | grep -v '^HidroVibe/Chrome/Theme.swift:' | grep -v 'theme-audit: allow' | code_only || true)
if [ -n "$hits" ]; then
  echo "Hard-coded colours (use a Theme token, or mark deliberate ones with '// theme-audit: allow'):"
  echo "$hits"
  status=1
fi

# 2. preferredColorScheme: NSApp.appearance (ThemeStore) owns light/dark now; a view that forces a
#    scheme pins the app dark in a light theme (the sibling branches' RootView still has one).
hits=$(grep -rnE 'preferredColorScheme\(' HidroVibe --include='*.swift' | grep -v 'theme-audit: allow' | code_only || true)
if [ -n "$hits" ]; then
  echo "preferredColorScheme( found (ThemeStore sets NSApp.appearance; remove it):"
  echo "$hits"
  status=1
fi

# 3. A second full-window canvas paint: the board canvas is painted once (BoardClipView), the window
#    background by WindowTransparency, the launcher by RootView. Any other Theme.canvas /
#    Theme.boardCanvas fill stacks its alpha and kills Window transparency.
hits=$(grep -rnE 'Theme\.(canvas|boardCanvas)\b' HidroVibe --include='*.swift' \
  | grep -vE '^HidroVibe/(Chrome/Theme|Board/BoardScrollView|Chrome/WindowTransparency)\.swift:' \
  | grep -v 'theme-audit: allow' | code_only || true)
if [ -n "$hits" ]; then
  echo "Theme.canvas / Theme.boardCanvas painted outside the board, the window and the launcher (a second canvas kills transparency):"
  echo "$hits"
  status=1
fi

# 4. A terminal nobody themes: every file that makes a TerminalHost must register it with ThemeStore
#    (ThemeStore.makeTerminalHost() does both; a call to it is not a construction).
for f in $(grep -rlE '(^|[^A-Za-z0-9_])TerminalHost\(' HidroVibe --include='*.swift' || true); do
  if ! grep -qE '\.register\(' "$f"; then
    echo "$f: makes a TerminalHost( but never calls ThemeStore.shared.register( (the terminal would ignore themes)"
    status=1
  fi
done

# 5. applyTheme per file: a file that copies a Theme colour into a property or layer needs one.
for f in $(grep -rlE '[A-Za-z]+Color\s*=\s*.*Theme\.|Theme\.[A-Za-z]+.*\.cgColor' HidroVibe --include='*.swift' | grep -v '^HidroVibe/Chrome/Theme.swift$' || true); do
  if ! grep -q 'func applyTheme()' "$f"; then
    echo "$f: copies a Theme colour into an AppKit view but has no applyTheme()"
    status=1
  fi
done

# 6. applyTheme per class: every `class X: …NS…View…` whose body (up to the next top-level
#    class/struct/enum/extension/actor/protocol) copies a Theme colour must have its own
#    applyTheme(); another class in the same file having one is not enough.
for f in $(grep -rlE 'class [A-Za-z_][A-Za-z0-9_]* *:[^{]*NS[A-Za-z]*View' HidroVibe --include='*.swift' || true); do
  out=$(awk -v file="$f" '
    function close_class() {
      if (cls != "" && copies && !applies) printf "%s:%d: class %s copies a Theme colour but has no applyTheme() of its own\n", file, line, cls
      cls = ""; copies = 0; applies = 0
    }
    /^[[:space:]]*\/\// { next }
    /class [A-Za-z_][A-Za-z0-9_]* *:[^{]*NS[A-Za-z]*View/ {
      close_class()
      match($0, /class [A-Za-z_][A-Za-z0-9_]*/)
      cls = substr($0, RSTART + 6, RLENGTH - 6); line = NR
      next
    }
    /^(@[A-Za-z]+ )*((public|private|fileprivate|internal|open|final) )*(class|struct|enum|extension|actor|protocol) / { close_class(); next }
    cls != "" && /theme-audit: allow/ { next }
    cls != "" && (/[A-Za-z]+Color[[:space:]]*=[[:space:]]*.*Theme\./ || /Theme\.[A-Za-z]+.*\.cgColor/) { copies = 1 }
    cls != "" && /func applyTheme\(\)/ { applies = 1 }
    END { close_class() }
  ' "$f")
  if [ -n "$out" ]; then
    echo "$out"
    status=1
  fi
done

[ $status -eq 0 ] && echo "theme-audit: clean"
exit $status
