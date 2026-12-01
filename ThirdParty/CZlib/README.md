# zlib

The part of zlib 1.3.1 that compresses and uncompresses in memory, unchanged: `adler32.c`, `crc32.c`, `deflate.c`,
`trees.c`, `zutil.c`, `inflate.c`, `inftrees.c`, `inffast.c` and their headers. The file reading and writing
(`gz*.c`) is left out; `gzguts.h` is there only because `zutil.c` reads it. zlib's license is in `LICENSE`.

The local server compresses its answers with it for readers that take gzip (see `Linux/Compression.swift`). On
Linux and Windows this source is compiled into the service, so no machine needs a library installed. On a Mac the
service uses the zlib that ships with macOS, and this folder is not compiled.

To take a later version, replace the files with the ones of that version (https://zlib.net) and change the number
above.
