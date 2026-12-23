# 14. Pictures

Reader: anyone who changes `ichor.image`, `ui.image` or how textures reach the renderer.

**Ichor decodes PNG and JPEG with Blood's own `image` package and has no decoder of its own.** It reads sound files as Pillow does, and 928,000 damaged files brought no trap, no endless loop and no large allocation. `ichor.image` adds limits, shrinks photos, turns them upright and converts their colors to sRGB. `ui.image` hands the renderer the copy of a picture that fits its size on the screen, and does so in parts, because a large one at once would cost 40 ms.

All times are from our Linux machines and release builds, unless a line says otherwise.

On a Mac, thread 10 opened a JPEG of 4,000 by 3,000 pixels with EXIF orientation 6 (`lab/platform_photo`). It showed upright, complete and in the right colors, beside a round copy with `fit: .Cover`. A worker decoded it in 50 ms, to the same hash as on Linux. VoiceOver says "Holiday photo, image" and does not find the copy without a name. That was before `ui.image` chose between copies.

## Blood's decoder is good enough to reuse

The oracle is Pillow 13, which uses libjpeg-turbo and zlib. `lab/image_oracle/compare` holds the scripts.

| Files | Result |
|---|---|
| 2,125 sound files: PngSuite, Blood's own fixtures, and 1,500 generated ones in every color type, depth, filter and sampling | 2,109 are the same to the bit. Both refuse 13. We refuse one more, `xcsn0g01.png`, whose checksum is wrong. One JPEG with damaged restart markers differs in 56 pixels, and is in the list twice |
| 348,000 damaged files, given to Blood's decoder | No trap, none over 0.1 s, none over 25 MB. 83 damaged PNG files gave other pixels than Pillow, all because of bits in the clear color that the standard says to ignore |
| 460,000 damaged files, given to `ichor.image.decode` | No trap, none over 0.1 s, none over 13 MB |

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
| 12 MP JPEG | 0.13 s, 67 MB | 0.16 s, 25 MB | 0.05 s, 6 MB |
| 12 MP JPEG, progressive | 0.18 s, 97 MB | 0.24 s, 42 MB | 0.11 s, 40 MB |
| 12 MP PNG | 0.15 s, 95 MB | 0.18 s, 95 MB | 0.15 s, 94 MB |
| 48 MP JPEG | 0.79 s, 246 MB | 0.42 s, 32 MB | 0.21 s, 17 MB |
| 48 MP JPEG, progressive | 1.11 s, 302 MB | 0.62 s, 152 MB | 0.42 s, 150 MB |
| 48 MP JPEG with full color, 4:4:4 | 1.44 s, 430 MB | 0.96 s, 293 MB | 0.69 s, 291 MB |
| 48 MP PNG | 0.90 s, 329 MB | 0.76 s, 325 MB | 0.70 s, 325 MB |

## The EXIF orientation is read by hand

Blood's `image` ignores EXIF, so a photo taken upright would lie on its side. `upright.blood` finds the orientation and turns the pixels. Our reader and the decoder have to agree on where a segment begins: a marker without a length, such as `ff 01`, moved ours out of step until a planted bug showed it. The property test therefore gives our reader damaged files directly, also those that the decoder refuses.

## Colors are converted to sRGB

Blood's `image` ignores color profiles, so a photo in Display P3 looked dull. `profile.blood` reads the ICC profile of a PNG or JPEG file and converts the picture after it is shrunk, before its smaller copies are made.

**It reads only profiles that describe three lights, each with a column of a matrix and a curve.** Cameras, phones and displays write those. Profiles for gray, for print and with tables are passed over. So are the PNG chunks `cHRM`, `gAMA` and `cICP`. The oracle is LittleCMS, with relative colorimetric intent (`color.py`):

| Files | Largest difference from LittleCMS, out of 255 | Without conversion |
|---|---|---|
| 25 made files: every kind of curve, six sets of primaries, and a JPEG whose profile is in two parts | 1 | up to 180 |
| 39 of the Compact ICC Profiles, which other people wrote | 1 | up to 179 |
| 4 photos and a logo in Display P3, and 2 photos without a profile | 1 | up to 103 |
| A screenshot from a Mac, and Apple's own copies of it in Display P3 and sRGB | 1 | up to 114 |

**A bad profile never costs the picture.** The picture then counts as sRGB. A profile has to add up to white and to have three curves that rise from black to white, with between a tenth and 0.6 of the light half way. Without the last rule, one wrong byte in a gamma made a picture nearly black. `damage.py ... profile` damages only the profile and repairs the checksums:

| What became of 120,000 pictures | |
|---|---|
| The colors of the sound profile | 23,994 |
| Counted as sRGB | 93,262 |
| Other colors, because the damaged profile still makes sense | 2,744 |

The worst of these other colors were 12 of 255 off on average. Passing over a profile of Display P3 costs about 11.

The screenshot comes from `screencapture` on a cloud Mac. Apple's `sips` matched it to Display P3, and `decode` brings five flat colors back to within 3 of 255, as LittleCMS does. The virtual display of that Mac is described as sRGB, so the screenshot itself needs no conversion. Its curves, tables of 1,024 values, are read correctly: with the columns of Display P3 in the same profile, the largest difference from LittleCMS is 1.

A profile may have at most 1 MB when it is unpacked, so a chunk that unpacks to 1 GB costs nothing.

Converting takes 13 ms for each megapixel of the shrunk picture. A 12-megapixel photo in Display P3 takes 0.28 s instead of 0.12 at the default size, and 0.19 s instead of 0.16 at 1,600 pixels. A file in sRGB, or without a profile, is not converted and takes no longer.

What sRGB cannot show is cut off at the edge of each light, as most programs do. Showing it would need a window in Display P3.

## Cloning a picture copies its pixels

A picture sits in the application's state, and tests clone the state again and again. Blood 0.0.19 has no way to share the pixels there: `Shared` and `CancelSource` are linear, a `Storable` state may hold no slice, and it refuses a `Clone` written by hand. Costs at 16.8 megapixels (`blood run --release lab.image_bench.costs.main`):

| Step | Time |
|---|---|
| Clone | 45 to 55 ms, or 3 ms for each megapixel |
| `Picture.from_rgba`, opaque | 81 to 97 ms, of which the smaller copies take 35 |
| `Picture.from_rgba`, with alpha | 107 to 112 ms |
| Comparing two pictures, or hashing one | Too short to measure, because it only looks at a stamp of 128 bits |

The stamp is half of the BLAKE3 hash of size and pixels, so not even an attacker can make two pictures that share one. Pictures with the same stamp share a texture.

## A picture holds copies of itself, each half as large

The renderer mixes four texels for each pixel. At less than half its size it therefore skips texels, and thin lines break up. So a `Picture` also holds itself at half its size, at a quarter and so on, down to one pixel. Each pixel of a copy is the average of four in the one before. `ui.image` hands over the smallest copy that has a pixel for each pixel of the display. The error is against Pillow's Lanczos filter, out of 255, drawn by the CPU renderer:

| Picture | Drawn at | Error with the whole picture | Error with a copy |
|---|---|---|---|
| Photo, 600 by 400 | 120 by 80 | 29.2 | 8.4 |
| Photo, 600 by 400 | 200 by 133 | 23.9 | 11.0 |
| Screenshot of code, 1,360 by 2,400 | 200 by 353 | 16.5 | 5.7 |
| Screenshot of code, 1,360 by 2,400 | 300 by 529 | 14.7 | 6.8 |

It saves the most on the GPU. These are 30 photos of 12 megapixels in a grid, each drawn 400 pixels wide:

| Way | In the state | On the GPU |
|---|---|---|
| Whole pictures without copies | 1,460 MB | 1,460 MB |
| Mipmaps in the renderer | 1,950 MB | 1,950 MB |
| **A copy that `ui.image` chooses** | 1,950 MB | 23 MB |
| The same, decoded with `longest: 400` | 19 MB | 14 MB |

The rules for the choice:

- **Device pixels of the drawn picture count**, not the points of the box. `Cover` draws a picture larger than its box, and a window may move to a display with another scale.
- **A larger copy comes as soon as the one in use is too small.** A smaller one comes only when the one in use is two steps too large. A box that wavers around a border therefore copies nothing: one that went from 160 pixels to 17, wavered 60 times and grew back copied three textures in 284 sizes.
- **The old copy shows until the new one is complete.**
- **Nothing is copied before the size is known.** Only layout knows it when neither side is fixed. Then the view runs once more in that event, together with the second run that a canvas may need. Resting pictures, and boxes that change size without crossing a border, cause none.

## A picture goes to the renderer in strips of 4 MB

The whole picture of 67 MB takes 40 ms the first time and 8 ms when the memory is warm, and that is only the first of three copies. A strip of 4 MB, copied three times, takes 1.2 to 1.3 ms. The very first one took up to 4.8 ms, in memory that nobody had touched yet.

So each frame copies at most 4 MB. A picture drawn with up to one megapixel shows in the first frame, and one with 16.8 after 16. Until all of it is there the box stays empty, but has its final size. The view runs once before each of these frames, because `paint` cannot see the state.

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
| Without pictures | 1,032,296 | |
| With `ui.image` | 1,132,600 | 100,304 |
| With `ichor.image.decode` | 1,925,528 | 792,928 |

A program without pictures grew by 1,784 bytes when they came. `ichor` does not depend on `ichor.image`, so only an application that names the package has the decoders in it. About 330 KB of them is the two Lanczos filters, and 14 KB is for color profiles.

## What is missing

- **Colors beyond sRGB**, which need a window in Display P3.
- **HEIC**, which is what an iPhone saves by default, and other formats such as WebP and GIF. Blood's `image` decodes some of them. Nobody has run damaged files through those.
- **A preview while a photo loads.** It appears as a whole.
- **Not verified:** the time that a GPU takes for a strip, the first frames on a Mac while a picture is copied, the choice of copies on a Mac, and a screenshot from a display whose colors go beyond sRGB, such as that of a MacBook.

## How to repeat it

```sh
uv venv /tmp/pil && uv pip install --python /tmp/pil/bin/python pillow numpy
blood build --release lab.image_oracle.main -o /tmp/oracle
cd lab/image_oracle/compare
/tmp/pil/bin/python -I sound.py /tmp/oracle FILE...
/tmp/pil/bin/python -I damage.py /tmp/oracle raw 300000 1 /tmp/kept FILE...
/tmp/pil/bin/python -I damage.py /tmp/oracle ours 300000 1 /tmp/kept FILE...
/tmp/pil/bin/python -I slow.py /tmp/oracle
/tmp/pil/bin/python -I color.py /tmp/oracle [FILE...]
/tmp/pil/bin/python -I color.py make /tmp/icc
/tmp/pil/bin/python -I damage.py /tmp/oracle profile 40000 1 /tmp/kept /tmp/icc/*
```

The table of scrolling comes from a test that is not kept, because it needs to set the limit, which is private to `ichor`.
