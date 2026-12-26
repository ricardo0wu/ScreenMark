# Initial Windows evidence

`windows11-arm64-x64-startup.txt` corresponds to source commit 21e7f22 and ZIP SHA256 1f2232b1146ae1016e667c9f1757edd69a2636fdfbecea509c9fbd8fa51c15e7. Package unzipped and executed as the existing unelevated user in session 1 of Parallels Windows 11 build 26200 ARM64. The x64 process ran under emulation. Own-window PNG was inspected; only test text and background appear. No desktop/audio capture occurred.

A later package at source 6210fa6 (ZIP SHA256 c26426226fbc4fda42cc4f113b812da7b600e207ee663af46de9afc8981f3c53) also passed actual shelf and isolated selection layout/own-visual rendering. Evidence is under the worker-created host temporary transfer directory, never user screenshots. The backend changed subsequently to a net48 child process; these initial backend checks do not validate the new backend.
