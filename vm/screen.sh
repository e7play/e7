#!/usr/bin/env bash
# Screenshot the VM (vm/win10-qmp.sock) and describe it without a display: coarse brightness map + OCR.
#   vm/screen.sh [name] [ocr-lang]      -> vm/shots/<name>.png, ASCII map on stdout, OCR text at the end
name=${1:-screen}
lang=${2:-eng+chi_sim}
dir="$(cd "$(dirname "$0")" && pwd)"
png="$dir/shots/$name.png"
mkdir -p "$dir/shots"
python3 "$dir/qmon.py" shot "$png" >/dev/null || exit 1
python3 - "$png" <<'EOF'
import sys
from PIL import Image
im = Image.open(sys.argv[1]).convert("RGB")
w, h = im.size
cw = ch = 24
ramp = " .:-=+*#%@"
print("     " + "".join(str((x // 10) % 10) if x % 10 == 0 else " " for x in range(0, w, cw)))
for y in range(0, h, ch):
    line = ""
    for x in range(0, w, cw):
        px = list(im.crop((x, y, x + cw, y + ch)).getdata())
        b = sum((r + g + b) / 3 for r, g, b in px) / len(px)
        line += ramp[min(9, int(b / 25.6))]
    print(f"{y:4d}" + line)
EOF
echo "--- OCR ($lang) of $png ---"
python3 - "$png" <<'EOF'
import sys
from PIL import Image
im = Image.open(sys.argv[1])
im.resize((im.width * 2, im.height * 2), Image.LANCZOS).save(sys.argv[1][:-4] + "-2x.png")
EOF
tesseract "$dir/shots/$name-2x.png" - -l "$lang" --psm 3 2>/dev/null | grep -v '^\s*$'
