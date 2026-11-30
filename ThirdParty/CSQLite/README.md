# SQLite

`sqlite3.c` and `include/sqlite3.h` are the SQLite amalgamation, version 3.51.1, unchanged. SQLite is in the
public domain (https://www.sqlite.org/copyright.html).

The service keeps its history in `tokenmeter.db` (see `App/Database.swift`). On Linux and Windows this source is
compiled into the service, so no machine needs a library installed and the static Linux build stays static. On a
Mac the service and the app use the SQLite that ships with macOS, and this folder is not compiled.

To take a later version, replace the two files with the ones from the amalgamation of that version
(https://www.sqlite.org/download.html) and change the number above.
