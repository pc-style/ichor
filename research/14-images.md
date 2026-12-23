# 14. Pictures

Reader: anyone who changes `ichor.image`, `ui.image` or how textures reach the renderer.

**Ichor decodes PNG and JPEG with Blood's own `image` package and has no decoder of its own.** It reads sound files as Pillow does, and 748,000 damaged files brought no trap, no endless loop and no large allocation. `ichor.image` adds limits, turns photos upright and shrinks them. `ui.image` copies a picture to the renderer in parts, because a large one at once would cost 40 ms.

All times are from our Linux machines and release builds. Nothing here ran on a Mac or a GPU.

## Blood's decoder is good enough to reuse

The oracle is Pillow 13, which uses libjpeg-turbo and zlib. `lab/image_oracle/compare` holds the scripts.

| Files | Result |
|---|---|
| 2,125 sound files: PngSuite, Blood's own fixtures, and 1,500 generated ones in every color type, depth, filter and sampling | 2,109 are the same to the bit. Both refuse 13. We refuse one more, `xcsn0g01.png`, whose checksum is wrong. One JPEG with damaged restart markers differs in 56 pixels, and is in the list twice |
| 348,000 damaged files, given to Blood's decoder | No trap, none over 0.1 s, none over 25 MB. 83 damaged PNG files gave other pixels than Pillow, all because of bits in the clear color that the standard says to ignore |
| 400,000 damaged files, given to `ichor.image.decode` | No trap, none over 0.1 s, none over 13 MB |

Random damage does not find slow files, so `slow.py` builds 24 of them by hand. These are the worst:

| File | Bytes | Time | Memory | Result |
|---|---|---|---|---|
| CMYK JPEG of 50 megapixels with 60 empty scans | 395,551 | 2.2 s | 480 MB | a picture |
| JPEG of 50 megapixels with 60 empty scans | 297,780 | 1.1 s | 432 MB | a picture |
| PNG of 44 megapixels with 16 bits | 256,674 | 1.0 s | 422 MB | a picture |
| JPEG of 50 megapixels with 1,000 empty scans | 366,400 | 0.3 s | 289 MB | `Damaged` |
| PNG of 100 by 100 with 400 MB of data | 388,852 | 0.0 s | 12 MB | `Damaged` |

A file of 65 bytes that claims 67 megapixels is refused before anything is allocated.

## What `decode` lets in

- **At most 50 megapixels**, and 67 if the caller asks. A photo of 48 megapixels passes.
- **At most 4,096 pixels on the longer side** unless the caller asks for up to 16,384, which is the most that Metal takes. A larger picture is shrunk with a Lanczos filter.
- **At most 65,536 chunks in a PNG file.** libpng writes one for every 8 KB, so this is 512 MB of file.
- **Bytes after the end of a PNG file are ignored**, as browsers do. The decoder itself refuses such files.
- A side of more than about 2.7 million pixels is refused when it has to shrink, because the table of filter weights would get too large.

**`decode` shrinks with `image.resample`, and with `image.resize_with_cap` above 32 megapixels**, which the first refuses. Both are Lanczos filters. `resample` gives the same bytes as Pillow and takes half the time: 35 ms instead of 74 from 12 megapixels to 400 pixels. Over a whole file that saves 20 to 30 % for a PNG of up to 32 megapixels and 0 to 6 % for a JPEG, whose decoder does most of the shrinking. It adds 120 KB to a program that decodes.

JPEG can be decoded at an eighth, a quarter or half of its size. `decode` does that when it is enough, because it takes less memory. An eighth also takes less time. Half takes twice as long as the whole.

Time and memory of `decode` for photos of 12 and 48 megapixels, by the longer side that was asked for:

| File | 4,096 (the default) | 1,600 | 400 |
|---|---|---|---|
| 12 MP JPEG | 0.10 s, 51 MB | 0.17 s, 25 MB | 0.05 s, 6 MB |
| 12 MP JPEG, progressive | 0.18 s, 97 MB | 0.24 s, 42 MB | 0.11 s, 40 MB |
| 12 MP PNG | 0.14 s, 95 MB | 0.17 s, 95 MB | 0.15 s, 94 MB |
| 48 MP JPEG | 0.79 s, 246 MB | 0.42 s, 32 MB | 0.21 s, 17 MB |
| 48 MP JPEG, progressive | 1.11 s, 302 MB | 0.62 s, 152 MB | 0.42 s, 150 MB |
| 48 MP JPEG with full color, 4:4:4 | 1.44 s, 430 MB | 0.96 s, 293 MB | 0.69 s, 291 MB |
| 48 MP PNG | 0.90 s, 329 MB | 0.76 s, 325 MB | 0.70 s, 325 MB |

## The EXIF orientation is read by hand

Blood's `image` ignores EXIF, so a photo taken upright would lie on its side. `upright.blood` finds the orientation and turns the pixels. Our reader and the decoder have to agree on where a segment begins: a marker without a length, such as `ff 01`, moved ours out of step until a planted bug showed it. The property test therefore gives our reader damaged files directly, also those that the decoder refuses.

## Cloning a picture copies its pixels

A picture sits in the application's state, and tests clone the state again and again. Blood 0.0.19 has no way to share the pixels there: `Shared` and `CancelSource` are linear, a `Storable` state may hold no slice, and it refuses a `Clone` written by hand. Costs at 16.8 megapixels (`blood run --release lab.image_bench.costs.main`):

| Step | Time |
|---|---|
| Clone | 41 to 44 ms, or 2.6 ms for each megapixel |
| `Picture.from_rgba`, opaque | 47 ms |
| `Picture.from_rgba`, with alpha | 78 ms |
| Comparing two pictures, or hashing one | Too short to measure, because it only looks at a stamp of 128 bits |

The stamp is half of the BLAKE3 hash of size and pixels, so not even an attacker can make two pictures that share one. Pictures with the same stamp share a texture.

## A picture goes to the renderer in strips of 4 MB

The whole picture of 67 MB takes 40 ms the first time and 8 ms when the memory is warm, and that is only the first of three copies. A strip of 4 MB, copied three times, takes 1.2 to 1.3 ms. The very first one took up to 4.8 ms, in memory that nobody had touched yet.

So each frame copies at most 4 MB. A picture up to one megapixel shows in the first frame, and one of 16.8 after 16. Until all of it is there the box stays empty, but has its final size. The view runs once before each of these frames, because `paint` cannot see the state.

In a window that also draws text, the view and `paint` took 0.8 ms on average and 1.1 ms at most for these frames. **The first one took 3.6 to 5.2 ms**, because its memory is new.

## Unused textures stay, up to 64 MB

A list draws only the rows in view, so a photo that scrolls away loses its box. Here a window of 400 by 900 points scrolls 60 points a frame, down and back three times. Rows are 300 points high. The time is that of the view and `paint`, which make two of the three copies.

| Photos | Way | Unused textures that may stay | Copied for each frame | Slowest frame | Frames in which a photo is missing |
|---|---|---|---|---|---|
| 800 by 600 | to row 26 | none | 359 KB | 0.4 ms | 0 of 600 |
| 800 by 600 | to row 26 | 64 MB | 0 KB | 0.0 ms | 0 of 600 |
| 1,600 by 1,200 | to row 10 | none | 1,329 KB | 0.8 ms | 21 of 200 |
| 1,600 by 1,200 | to row 10 | 64 MB | 17 KB | 0.7 ms | 0 of 200 |
| 1,600 by 1,200 | to row 20 | none | 1,424 KB | 0.9 ms | 51 of 450 |
| 1,600 by 1,200 | to row 20 | 64 MB | 757 KB | 0.9 ms | 27 of 450 |
| 1,600 by 1,200 | to row 20 | 128 MB | 7 KB | 0.7 ms | 0 of 450 |

The time does not matter much, but **photos over one megapixel flicker when they return**. 64 MB holds 8 photos of 1,600 by 1,200, which is more than two windows. On a longer way some flicker again, and nothing gets worse than without. The one that was left longest ago goes first. A photo that leaves half copied goes on from there when it returns.

## What a program pays

| Program that draws one text or one picture, on Linux | Bytes | More than the line above |
|---|---|---|
| Without pictures | 1,005,648 | |
| With `ui.image` | 1,097,512 | 91,864 |
| With `ichor.image.decode` | 1,882,696 | 785,184 |

A program without pictures grew by 1,784 bytes when they came. `ichor` does not depend on `ichor.image`, so only an application that names the package has the decoders in it. About 330 KB of them is the two Lanczos filters.

## What is missing

- **Color profiles.** Every file is taken for sRGB, so a photo in Display P3 looks dull.
- **Mipmaps.** The renderer reads four texels for each pixel, so a picture drawn at less than half its size looks rough. Until 05 adds them, decode a picture about as large as you show it.
- **Other formats**, such as WebP, GIF and HEIC, which is what an iPhone saves by default. Blood's `image` decodes some of them. Nobody has run damaged files through those.
- **A preview while a photo loads.** It appears as a whole.
- **Not verified:** Metal, the time that a GPU takes for a strip, and what VoiceOver says for `Role.Image`.

## How to repeat it

```sh
uv venv /tmp/pil && uv pip install --python /tmp/pil/bin/python pillow numpy
blood build --release lab.image_oracle.main -o /tmp/oracle
cd lab/image_oracle/compare
/tmp/pil/bin/python -I sound.py /tmp/oracle FILE...
/tmp/pil/bin/python -I damage.py /tmp/oracle raw 300000 1 /tmp/kept FILE...
/tmp/pil/bin/python -I damage.py /tmp/oracle ours 300000 1 /tmp/kept FILE...
/tmp/pil/bin/python -I slow.py /tmp/oracle
```

The table of scrolling comes from a test that is not kept, because it needs to set the limit, which is private to `ichor`.
