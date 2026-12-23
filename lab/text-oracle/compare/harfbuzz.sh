# harfbuzz.sh SEED: 400 random texts for each font and range, one line of results each. Run it in the repository's
# root. PYTHON needs uharfbuzz 0.45.0, which has HarfBuzz 10.2, and fonttools. The system fonts are Debian's fonts-noto-core and
# fonts-dejavu-core.
PYTHON=${PYTHON:-python3}
HERE=lab/text-oracle/compare; T=pkg/text/fonts; N=/usr/share/fonts/truetype/noto; D=/usr/share/fonts/truetype/dejavu
WORK=$(mktemp -d); trap 'rm -r "$WORK"' EXIT
blood build --release lab.text_oracle.main -o "$WORK/oracle" > /dev/null || exit 1
while read -r font range; do
  $PYTHON -I $HERE/fuzz.py "$1" 400 "$WORK/texts" "$range" "$font" &&
    $PYTHON -I $HERE/harfbuzz.py "$WORK/oracle" "$WORK/texts" auto "$font" > "$WORK/out" 2>&1
  echo "$(basename "$font") $range: $(tail -1 "$WORK/out" | cut -c1-120)"
done <<FONTS
$T/Inter-Regular.ttf 20-7e,a0-17f
$T/Inter-Regular.ttf 41-7a,300-36f,1e00-1eff
$T/Inter-Regular.ttf 370-52f
$T/JetBrainsMono-Regular.ttf 21-2f,3a-40,5b-60,7b-7e
$T/JetBrainsMono-Regular.ttf 20-7e,300-36f
$T/NotoSansArabic-Regular.ttf 600-65f,66e-6ff
$T/NotoSansArabic-Regular.ttf 621-65f
$T/NotoSansArabic-Regular.ttf 750-77f,8a0-8ff
$T/NotoSansHebrew-Regular.ttf 591-5f4
$N/NotoNaskhArabic-Regular.ttf 621-65f,670-6d3
$N/NotoNastaliqUrdu-Regular.ttf 621-652,679-6d3
$N/NotoSansThai-Regular.ttf e01-e5b
$N/NotoSansLao-Regular.ttf e81-edf
$N/NotoSans-Regular.ttf 20-7e,300-36f,400-4ff
$N/NotoSansAdlam-Regular.ttf 1e900-1e95f
$N/NotoSansSyriac-Regular.ttf 700-74f
$N/NotoSansThaana-Regular.ttf 780-7b1
$N/NotoSansNKo-Regular.ttf 7c0-7ff
$D/DejaVuSans.ttf 41-7a,300-36f
$D/DejaVuSans.ttf 621-65f,66e-6ff
$D/DejaVuSans.ttf 5b0-5ea
FONTS
