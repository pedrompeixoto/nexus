#!/bin/sh
# Serves the design system page (design/index.html) and opens it in the browser.
# Browsers block a page opened straight from disk from reading the token files
# in design/tokens/, so the page needs a local server.
#
#     design/serve.sh          # http://localhost:8000
#     design/serve.sh 8080     # another port
#
# Press Ctrl-C to stop.

set -eu

port="${1:-8000}"
dir="$(cd "$(dirname "$0")" && pwd)"
url="http://localhost:$port/"

echo "Serving the design system at $url (Ctrl-C to stop)"
(sleep 1 && open "$url") &
exec python3 -m http.server "$port" --bind 127.0.0.1 --directory "$dir"
