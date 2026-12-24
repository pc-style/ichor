# 08. Text

`ichor.text` goes from a string, fonts and a width to positioned glyphs, and from glyphs to atlas bitmaps. It is one font engine written in Blood, with no foreign code. Shaping matches HarfBuzz and color emoji match Chrome, apart from the cases listed under [What does not work](#what-does-not-work).

**Verified** means an experiment or a test in this repository shows it, and names it. **Read** means it comes from source code or a specification. **Unverified** means neither. Everything here ran on x64 Linux only.

## Decisions

| Question | Choice |
|---|---|
| Engine | Blood on every platform. HarfBuzz, FreeType and Chrome only check it |
| Unit of layout | One text per line or paragraph, never a whole buffer |
| Width | Shaping does not know it. A new width only breaks lines again |
| Cache | Whole texts, kept until all of them together take about 5 MB. Then those that two frames did not use make room. No cache of words |
| A changed line | From 256 bytes on, only what is near the change is shaped again |
| Pixels | Integer area coverage, four horizontal positions to a pixel, whole-pixel baselines, no hinting |
| Color emoji | Vector fonts (`COLR`), painted by our rasterizer into premultiplied RGBA |
| Coding fonts | An emoji takes two cells. `Style.grid` extends that to all wide characters |
| Missing characters | Reported as a list. Shaping never opens a file |

## Why our own engine

The alternative was CoreText on macOS and HarfBuzz with FreeType on Linux, behind one interface. That means two foreign bridges, and layouts that differ between machines, so a headless test could not say what a user sees.

Blood had part of what an engine needs (read):

| Where in Blood | Has | Lacks |
|---|---|---|
| `std/unicode.blood` | Grapheme clusters (UAX 29), cell widths | Bidi, line breaking, scripts, joining |
| `pkg/ui/host/text.blood` | Widths measured by the host's window | Glyphs. Without a host it counts 7.8 points a character |
| `pkg/pdf/text.blood` | Text taken out of a PDF | Font parsing |
| `pkg/math/tex/sfnt.blood` | Character maps and the `MATH` table | Outlines and shaping |

Rune took the same road: `rune-font` is an OpenType engine without outside dependencies (read, `rune-font/src/lib.rs:1`). Ours is 9,700 lines with its tests and tables.

The price is the native look on macOS. Rune found that matching CoreGraphics takes CoreGraphics' own pipeline, and that emboldening only comes near it (read, `rune/research/23-text-quality.md:47`). **CoreText can still be added per face**, behind `Rasterizer.glyph`, without touching layout.

## From text to pixels

1. `resolve_levels` finds the direction of each character (UAX 9).
2. `LineBreaker` finds where lines may break (UAX 14), and `std` finds the clusters (UAX 29).
3. Each cluster gets a script and a font: the style's own, else the first fallback that has all of it. Emoji try color fonts first.
4. A run is a stretch with one font, script, style and direction. The shaper maps it to glyphs, then applies the font's `GSUB` and `GPOS` tables.
5. `TextEngine.wrap` cuts the shaped text into lines, puts them in visual order, and aligns or shortens them.
6. `Atlas.glyph` draws a glyph the first time it is asked for, and leaves its bytes for the renderer.

`pkg/text/types.blood` holds the types that pass between these steps.

A font plan is built once for each font, script and set of features. For each glyph it knows which subtables can start on it, and which glyphs can come second in a ligature. A lookup runs only when the line has something for it. JetBrains Mono has 421 substitution lookups, and testing them all on every line took over half the time.

Loading a font also unpacks its glyph classes and its kerning classes, so that a glyph's class takes two reads and not a binary search. Together these took a cold start of 10,000 lines from 412 to 445 ms down to about 100 ms (verified, `lab/text-bench`). They are small (verified by a scratch test, in bytes of numbers held):

| Font | Glyphs | Classes, once per font | Plan, per script and features |
|---|---|---|---|
| Inter | 2,937 | 30 KB | 16 KB |
| JetBrains Mono | 1,754 | 3 KB | 24 KB |
| Noto Sans Arabic | 1,399 | 3 KB | 10 KB |
| Noto Sans JP, complete | 17,936 | 10 KB | 72 KB |
| FreeSerif, the most classes of 303 fonts | 13,477 | 148 KB | 57 KB |

A font stops getting class maps once it holds 65,536 numbers or 256 maps. What is left is looked up in the file, with the same result.

## How it was checked

**Unicode 18.0.0's own test files** pass completely (verified, `lab/text-conformance`):

| File | Cases | Failed |
|---|---|---|
| `LineBreakTest.txt` | 19,346 | 0 |
| `GraphemeBreakTest.txt` | 853 | 0 |
| `BidiTest.txt` | 770,241 | 0 |
| `BidiCharacterTest.txt` | 91,707 | 0 |

**Shaping against HarfBuzz 10.2** (verified, `lab/text-oracle/compare/harfbuzz.sh`). For each of 21 pairs of a font and a range of characters, 400 random texts were shaped with four seeds. The fonts cover Latin, Greek, Cyrillic, Arabic, Nastaliq, Hebrew, Thai, Lao, Adlam, Syriac, Thaana and N'Ko. Glyphs and positions are the same except for the Syriac and Arabic cases below. All 5,235 sequences in `emoji-test.txt` also give the same glyphs. Of 2,201 letters that 52 fonts lack but have the parts of, 80 differ, most of them in Noto Mono, which has no places for marks.

**Coverage against exact area** (verified, `compare/coverage.py`). The exact area is the glyph drawn by FreeType 16 times larger and averaged. Numbers are levels of 255, as a mean over the pixels a glyph touches.

| Font | Pixels | Ours | FreeType |
|---|---|---|---|
| Inter | 28 | 1.23 | 1.74 |
| JetBrains Mono | 28 | 1.13 | 1.63 |
| Noto Sans Arabic | 28 | 1.92 | 2.52 |
| Noto Sans Hebrew, CFF | 40 | 1.05 | 2.58 |
| Noto Sans JP, CFF in parts | 32 | 1.16 | 2.77 |

Single pixels in Inter and Noto Sans Arabic are off by up to 117, by the same amount in both engines. The likely cause is contours that overlap at an edge (unverified).

**Color against Chrome 159** (verified, `compare/chrome.py`). 5,216 emoji at 48 pixels differ by 1.5 of 255 per channel on average, and by 5.3 for the worst one. The specification asks for gradients in linear light. We mix them as sRGB bytes and still match Chrome this closely, so designers get what browsers show.

**Damaged fonts** have a section of their own [below](#damaged-fonts).

## Damaged fonts

**No damaged font we made stops the program, hangs it or takes memory without limit** (verified, see the search below). `Face.load` refuses a file that no text can be drawn with, and its documentation says which files those are. Whatever else is broken is left out, and the rest of the font works.

A damaged font can still do this:

- Draw wrong glyphs, or none. Kerning, ligatures and marks can be missing.
- Lose all lookups of a script, or of the whole font, once they have used up a limit. Its glyphs are then plain until the fonts change. Text that was shaped earlier keeps its shape, so for a while a word can look different in two places.
- Take time and memory up to the limits. Shaping plans may take 32 MB together, and the layers of a color glyph 32 MB.

Limits are counted in steps of 1 to 8 ns, so the same font gives the same result on a slow machine. Sound fonts means 303 installed ones, and Noto's vector emoji for color (verified by scratch builds that printed the counts).

| Limit | How much | When it is reached | Sound fonts need |
|---|---|---|---|
| One run | 1 million steps and 131,072 per character. From about 2,000 characters on, 268 million and 4,096 per character | The script loses its lookups. A long run only stops there | Under half |
| All text of a font | 268 million steps to begin with. Each character earns 65,536, and no more than the first sum is saved | The font loses its lookups | 41 per character in the middle. 46,000 for typing Sanskrit in Noto Sans Grantha, the slowest, and 57,000 for its worst word |
| Glyphs in a run | 256, and 32 per character | No more are added | 2 per character |
| One plan | 2 million table entries | The other lookups are left out | 77,000 |
| One glyph | 8.4 million steps, 65,536 points, 256 parts | It draws nothing | A 28th at 1,000 pixels |
| One color glyph | 512 steps more for each pixel of the em square | It draws nothing | 250 |

Nobody has a reason to stack 40,000 marks on one letter, but a sound font reaches the limit of a run there, and the last marks are not placed.

The slowest work we could make a font ask for (verified, `compare/slowest.py`, same machine as under [Time](#time)):

| Case | Time |
|---|---|
| 2,000 letters with contexts that nearly fit, in one run | 0.4 s |
| 20,000 runs of one letter | 0.3 s |
| One color glyph at 48 pixels, and at 1,000 | 36 ms and 1.8 s |
| 150 different glyphs of 65,400 points at 16 pixels, and at 48 | 2.3 s and 5.2 s |

**The last row is the largest cost left.** The limit is for one glyph, and nothing adds them up. The atlas draws each glyph once for a size and position, also one that comes out empty, so this is paid once and not in every frame.

**The search.** `compare/damage.py` changes bytes, counts, offsets, lengths and whole tables, cuts files, and damages directories and the headers of collections. It puts each font to every use: loading, shaping in both directions, typing into a long line, wrapping, carets, and drawing at two sizes, with 2 GB of memory and 20 seconds. Before there were limits, 1,500 cases gave one trap and two hangs. 402,000 cases while the limits were made and 110,000 since then gave none.

```
blood build --release lab.text_oracle.main -o /tmp/oracle
T=pkg/text/fonts
python3 -I lab/text-oracle/compare/damage.py /tmp/oracle 20000 SEED /tmp/kept $T/*.?tf $T/Inter-Regular.ttf+$T/NotoSansArabic-Regular.ttf
python3 -I lab/text-oracle/compare/slowest.py /tmp/oracle
```

`A.ttf+B.ttf` makes a collection of both. A run of 20,000 takes one to two minutes on 8 cores. It prints every trap, every case over two seconds or 300 MB, and keeps that font in `/tmp/kept`. `DIFFERS` means that typing gave something else than shaping the whole line. All 17 such cases in the last 90,000 had used up a limit in one of the two ways only.

Random damage does not find slow fonts. In 180,000 cases it missed one that kept 2,000 letters busy for over 20 seconds. Whoever adds a loop over something from the file should give it a cost and a case in `slowest.py`. `damage_tests.blood` has one small font for each kind of failure.

## Time

Release build, 2.6 GHz Xeon orb, first 10,000 lines of each file. Ranges are over three runs, each the fastest of 7 repeats. Runs differ by up to 30%, because the machine is shared (verified, `lab/text-bench`).

| Case | `sync.blood`, JetBrains Mono | GPUI's `window.rs`, Inter |
|---|---|---|
| Shape every line, new engine | 83 to 103 ms | 80 to 82 ms |
| Shape and wrap every line | 86 to 108 ms | 84 ms |
| Through the cache, cold | 91 to 112 ms | 77 to 79 ms |
| Every line again, cached | 2.1 to 2.4 ms | 1.6 to 1.8 ms |
| Every line at a new width | 4.6 to 5.2 ms | 2.2 to 2.4 ms |
| 60 lines on screen, unchanged | 4.3 to 5.6 µs | 4.5 to 4.8 µs |
| **60 lines on screen, one edited** | **28 to 35 µs** | **23 to 24 µs** |

HarfBuzz 10.2 called from Python took 188 to 257 ms and 102 to 132 ms for shaping the same lines (verified, `compare/timing.py`).

A line costs 8 to 11 µs cold. An editor that lays out only what it shows opens a file in under a millisecond of text work. One that needs the height of every wrapped line pays the full 0.1 s once, and should spread it over frames.

A jump in a `ui.list` to rows that were never shown costs 16.7 million instructions. A letter typed into a field of 5,000 costs 3.3 million, and cost 12.1 before only what is near it was shaped (verified, `lab/perf-controls` under callgrind, full LTO).

Drawing an emoji for the first time takes about 0.1 ms at 32 pixels, shaping included. Shaping and wrapping with warm memory, and asking the cache for a known text, allocate nothing (verified, `shape_tests.blood` and `cache_tests.blood`).

## A letter in a long line

**A letter typed into 10,000 characters of code costs 0.14 to 0.23 ms with its picture, where it took 5.0 to 5.5 ms** (verified, `lab/text-line`, a `ui.field` in Inter and JetBrains Mono, full LTO, three runs). Shaping was 92% of the work before. Event means everything but the picture:

| Line | Event before | Event now | Picture before | Picture now |
|---|---|---|---|---|
| Code, 1,000 | 412 to 426 µs | 16 to 23 µs | 39 to 41 µs | 11 µs |
| Code, 10,000 | 4.7 to 5.1 ms | 0.12 to 0.21 ms | 0.28 to 0.37 ms | 16 to 19 µs |
| Code, 100,000 | 49 to 64 ms | 1.5 to 2.8 ms | 3.0 to 4.8 ms | 0.12 to 0.18 ms |
| English, 100,000 | 124 to 171 ms | 1.5 to 2.7 ms | 3.5 to 4.8 ms | 0.11 to 0.15 ms |
| Arabic, 1,000 | 339 to 478 µs | 100 to 109 µs | 37 to 74 µs | 18 to 19 µs |
| Arabic, 100,000 | 30 to 38 ms | 10 to 14 ms | 3.5 to 4.7 ms | 0.25 to 0.38 ms |

**The picture looks up only the glyphs near what shows.** A label of more than 256 glyphs keeps those that the clip lets through in this picture, motion included, and half as many on every side. While what shows stays inside that part, the kept glyphs are drawn again. `Face.reach` says how far a glyph can draw from its origin: usually 1 or 2 ems, but 9.75 for one in Noto Sans Arabic. For short labels that question costs more than it saves, so they keep all their glyphs.

A letter in a line of 100 costs the same as before (instructions within 2%). Shaping 10,000 short lines from nothing costs 1.3% more. The English line has accents that each moved the rest of the text when they joined their letter. They now move it once, and shaping all of its 100,000 characters from nothing takes 18 ms instead of 121 to 158.

While a long text is shaped, each lookup ties together the glyphs it looks at. A gap that no tie crosses is a cut: both sides come out the same whatever the other holds. After a change, the engine shapes a window that starts and ends at a cut, with one more cut on either side of the change. If those two still hold, the rest of the line did not notice, and the old glyphs stay. If not, it tries 8 and then 64 cuts. `pkg/text/change.blood` has the details.

**The result is the same to the last bit** (verified, `oracle edits`). 969,600 random changes in long lines were compared with shaping the whole line, in 303 fonts and all scripts they have, with marks, joiners and letters a font has to put together. Of these, 699,624 were shaped in part. This search found that such letters were put together differently when another mark stood anywhere in the line. That is fixed, also for short texts.

What still grows with the line:

- The picture still passes over the place of every glyph to find those near, at about 1 to 4 ns each.
- Copying the glyphs and finding the lines takes 20 to 30 ns for each character.
- With any right-to-left character, the whole line is read again for directions, breaks and fonts, at about 130 ns for each character. Only shaping stays near the change.

The whole line is shaped again when over half of it is new, as after two changes far apart in one step, when a style changed elsewhere, when fonts were added, or when the cache no longer has an earlier version. It looks at the 64 newest long texts.

## Cache and atlas

GPUI keeps lines for one frame after their last use, by swapping two maps (read, `line_layout.rs:1176`). Rune keeps them within a budget, and breaks a cached layout again when only the width changed (read, `rune/research/28-resize-rewrap.md:57`: 2 µs instead of 30 for a paragraph).

`TextCache` keeps texts within a budget too. Until 38e2755 it dropped them after two frames, and a window that changed its size shaped texts out of sight again and again ([12-performance.md](12-performance.md)). It finds a text by its content, spans and direction, and holds the line breaks for each width beside it. Two widths of one text do not evict each other. Each answer also gives the range of widths for which it stays the same, so layout can skip the question.

One layout for a whole buffer is ruled out: it cost Rune 15.2 ms for each key pressed in a 50 KB text, against 0.10 ms with one per paragraph ([04-rune.md](04-rune.md)).

The atlas packs glyphs on shelves in pages of 1024 by 1024 texels with an empty texel between them. It gives up pages only when a frame begins, least recently used first, and only then does `epoch` change. A frame that runs out of room adds a page. A scene piece whose epoch is current can therefore keep its tiles.

## Cells

When all of printable ASCII has one width, the font counts as a coding font. An emoji next to it takes exactly two cells, shrunk if it is wider and centered if it is narrower. Spaces always come from the coding font.

`Style.grid` keeps every column in line, for terminals and strict editors. It is off by default, because it sets Chinese and Japanese about 20% wider than usual in JetBrains Mono. With it on:

- Characters of East Asian Width W and F take two cells. The table agrees with `EastAsianWidth.txt` for every code point (verified by a scratch test).
- Everything else from a fallback font takes one cell, the ambiguous characters included.
- Scripts that join their letters keep their widths.

## What does not work

Fonts:

- **Bitmap emoji fonts.** Fonts that store pictures (`CBDT`, `sbix`) fail to load with `NoGlyphs`. Debian's Noto Color Emoji and Noto's 3D fonts do (verified). Apple's font also stores pictures, but was not tried. A reader needs a PNG decoder, and Blood's `image` package has one. Until then a program ships Noto's vector font, version 2.051, which lacks the newest emoji of Unicode 18.
- **Variable fonts** draw their default weight only, and `CFF2` is not read.
- **Accents in some old CFF fonts.** Letters built from two others with `endchar` come out empty.
- **Fonts without places for marks**, such as Noto Mono. A letter that has to be put together gets its accent beside it. HarfBuzz guesses a place above.
- **System fonts** are not searched for. The platform has to find them and add them.

Scripts:

- **Syriac alaph.** Its special forms need the features `fin2`, `fin3` and `med2`, which are missing. Of 400 random texts, 22 to 42 come out different from HarfBuzz. Without the letter alaph, 1,200 of 1,200 match (verified).
- **Arabic marks after a symbol, with no letters near.** After ۞ (U+06DE) alone, marks such as U+0612 sit at the symbol's right edge, and at its left edge in HarfBuzz. We follow the line's direction, and HarfBuzz always sets Arabic from the right. This is 1 run of about 1,000 in two of the four seeds.
- **Tatweel with marks in DejaVu Sans** also differed, in 2 runs. That was the comparison's fault: told that the script is Arabic, HarfBuzz gives our glyphs (verified).
- **Devanagari and other scripts that reorder letters** come out in typing order (verified with क्षि).
- **Thai, Lao and Khmer** break lines only at spaces, because finding their words takes a dictionary.
- **Han characters** cannot follow a language yet. A style has none, so the order of the fallbacks decides between Chinese and Japanese shapes.

Layout and drawing:

- There is no justified text, no hyphenation and no vertical text.
- A glyph over 1024 pixels on a side comes out empty.
- In a grid, columns after Arabic can still shift, and an ambiguous character such as ① is shrunk to one cell.
- Fractions need the `frac` feature turned on. A fraction slash alone does not start one as it does in HarfBuzz (verified with 1⁄2 in Inter), and a font's `numr` and `dnom` forms are not used.
- Right-to-left text mirrors brackets and other characters that have a mirrored partner in Unicode. A font's own mirrored glyphs for the rest (`rtlm`) are not used.
- A `Ui` label has one style. `ui.paragraph` has several. Both can turn on `grid`.

HarfBuzz 15 places some stacked marks differently from 10.2. We match 10.2, and did not find out whether the change is deliberate.

Unverified: arm64, and color pages on Metal. The engine uses no fused multiply-add, and `positions and pixels are the same bytes on every machine` hashes the result for Latin, Arabic, Hebrew, Japanese and emoji. Running `blood test pkg/text` on a Mac settles the first.

## Next

1. Bitmap emoji, when someone needs Apple's.
2. Syriac alaph, a small addition to `pkg/text/shape/plan.blood`.
3. A language in `Style`, before Ichor is used for Chinese and Japanese interfaces.
4. Reordering for Indic scripts, the largest gap.
