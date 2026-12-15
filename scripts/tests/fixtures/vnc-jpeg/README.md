# Project-generated JPEG corpus

The input is an original 16×16 RGB PPM. Each channel is
`(x * 13 + y * 29 + channel * 43) % 256`, with x/y in 0..15 and channel in 0..2.
The pinned unmodified libjpeg-turbo 3.2.1 `cjpeg-static` encodes quality 90.
`baseline.jpg` uses default sequential coding, and `progressive.jpg` uses
`-progressive`.

For `progressive-66-scans.jpg`, `-scans` receives one DC scan
`0 1 2: 0 0 0 0;`, then 63 individual AC scans `0: k k 0 0;` for k=1..63,
then `1: 1 63 0 0;` and `2: 1 63 0 0;`. This is a valid 66-scan image;
the reference decoder accepts it with a 66-scan limit, while the production
wrapper must reject it at its 64-scan ceiling. An attempted 190-scan fixture
was refused by the tool's scan-script parser and is not used as evidence.

No user screen capture, external image or embedded ICC profile is present.
These original project fixtures follow the repository's project license.
