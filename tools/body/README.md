# The body

`Bite/Resources/Body/body.bin` is the body that "Your body" draws: MakeHuman's base mesh, its
young man's and young woman's shapes, the nine muscle by weight targets of each, and a reduced
skeleton of 30 bones with MakeHuman's own skin weights: 20 for the body, and five in each hand
(three rows of finger joints, the four fingers folding as one, and two for the thumb) so a hand
can close into a fist. MakeHuman's assets are CC0 (makehumancommunity/makehuman, makehuman/data),
so the packed file ships with the app.

To pack it again, with MakeHuman's data folder at hand:

```sh
python3 tools/body/pack_body.py <makehuman data folder> Bite/Resources/Body/body.bin
```

`pack_body.py` says what it reads and how the file is laid out. The app reads it in
`Bite/Services/BodyRig.swift` (Foundation only, so `tools/check.sh` loads, poses and skins it in
the logic tests); `Bite/Views/Body` draws it with Metal, from shaders compiled at run time
(`BodyShader.swift`), so the app needs no Metal toolchain to build. How it is drawn, in ink, is
in `Bite/Services/BodyInk.swift`: the line, the two tones of skin, the fat's dots.

## Seeing it without a Mac

`preview.sh` draws the same body on Linux or WSL: the app's own mesh, rig, poses and ink, through
a small software rasterizer (`Preview/main.swift`), into a PPM picture, in a few seconds. Use it
to check a pose, a hand or the look before a cloud Mac shows the real screen.

```sh
tools/body/preview.sh out.ppm                              # now and goal on the stage, in Glass
tools/body/preview.sh out.ppm move=flex outfit=clothes     # another pose, dressed
tools/body/preview.sh out.ppm single=now now=85:30 w=58 hpx=125   # one small still body
tools/body/preview.sh out.ppm zoom=hand.L:4 grip=1         # a fist, close up
```

Every option is listed at the top of `Preview/main.swift`. It mirrors `BodyShader.swift` by hand:
when one changes, change the other.

## The shader, checked without a Mac

Metal compiles the shader on the phone, the first time a body is drawn, so a slip in it never
fails a build: it shows as flat figures on the screen. `check_shader.sh` reads the shader out of
`BodyShader.swift` and runs it through clang as C++, against a small stand-in for Metal's library
(`ShaderCheck/metal_stdlib`). It catches syntax, a name that is a Metal type (a parameter called
`half` once got through), a wrong argument, a missing member. `tools/check.sh` runs it. A new
function or swizzle in the shader needs its line in the stand-in.
