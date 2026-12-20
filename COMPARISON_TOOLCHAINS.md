# Dev Toolchain Comparison: Google Jules vs. Antigravity DevBox

Both VMs ship the **same `/opt/environment_summary.sh` template** (here dated `Nov 17 22:39`, `3,847 B`, header renamed to `Antigravity environment check starting...`, with an added `Antigravity & GitHub CLI` section).

- **Google Jules (`2026-03` image):** [`evidence/RUNTIME_AUDIT.md`](https://github.com/sys-dissect/google-jules-sandbox-architecture/blob/5b78e8b/evidence/RUNTIME_AUDIT.md) and `GOLDEN_IMAGE_AND_HOST_SURFACE.md` (`5b78e8b`).
- **Antigravity DevBox (`2026-11` image):** [`data/raw/environment_summary.txt`](data/raw/environment_summary.txt), [`data/raw/toolchains.tsv`](data/raw/toolchains.tsv), and [`data/raw/phase9d/extra_toolchains.tsv`](data/raw/phase9d/extra_toolchains.tsv).

## Key Structural Shifts

- **`pyenv` path:** Moved from `/home/jules/.pyenv` → **`/opt/pyenv`**.
- **`nvm`:** Missing in Jules' audit shell (`nvm: not found`); active here with `v18.20.8`, `v20.20.2`, and **`v22.23.5`** (default).
- **Added Antigravity tooling:** `chrome-devtools-mcp 1.10.1`, `gh 2.103.3`, and Workspace CLIs (`gcalendar`, `gdocs`, `gdrive`, `gmail_go`, `gsheets`, `gslides`, all `cl/1047712747`).
- **Chrome / ChromeDriver skew:** Both images have a 1-major skew (Jules: `145`/`146`; Antigravity: `158`/`157`).

## Version-by-Version Table

| Group | Tool | Google Jules (`2026-03`) | Antigravity DevBox (`2026-11`) | Delta |
| :--- | :--- | :--- | :--- | :--- |
| **Python** | `python` / `python3` | `3.12.13` (also `3.10.20`) | **`3.12.16`** (also `3.10.22`) | patch ↑ |
| | `pip` | `26.0.1` | **`26.3`** | minor ↑ |
| | `pipx` | `1.4.3` | `1.4.3` | same |
| | `poetry` | `2.3.2` | **`2.5.1`** | minor ↑ |
| | `uv` | `0.10.8` | **`0.13.9`** | minor ↑ |
| | `black` | `26.1.0` | **`26.10.1`** | minor ↑ |
| | `mypy` | `1.19.1` | **`2.4.1`** | major ↑ |
| | `pytest` | `9.0.2` | **`9.2.0`** | minor ↑ |
| | `ruff` | `0.15.5` | **`0.17.5`** | minor ↑ |
| **NodeJS** | `node` | `v22.22.1` (`nvm` missing) | **`v22.23.5`** (`nvm`: `18.20.8`, `20.20.2`, `22.23.5`) | patch ↑ + `nvm` |
| | `npm` | `11.11.0` | **`12.2.2`** | major ↑ |
| | `yarn` | `1.22.22` | `1.22.22` | same |
| | `pnpm` | `10.30.3` | **`12.21.0`** | major ↑ |
| | `eslint` | `v10.0.2` | **`v10.15.0`** | minor ↑ |
| | `prettier` | `3.8.1` | **`3.10.1`** | minor ↑ |
| | `chromedriver` | `146.0.7680.66` | **`157.0.8103.78`** | +11 major |
| | `chrome-devtools-mcp` | *(absent)* | **`1.10.1`** | added |
| **Java** | `java` / `javac` | OpenJDK `21.0.10` | OpenJDK **`21.0.13.0.3`** | patch ↑ |
| | `mvn` | `3.9.12` | **`3.9.15`** | patch ↑ |
| | `gradle` | `8.8` | `8.8` | same |
| **Go / Rust / Bun** | `go` | `go1.24.3` | `go1.24.3` | same |
| | `rustc` / `cargo` | `1.94.0` | **`1.100.0`** | +6 minor |
| | `bun` | `1.2.14` | `1.2.14` | same |
| **C / C++** | `gcc` / `g++` | `13.3.0` | `13.3.0` | same |
| | `clang` / `clang++` | `18.1.3` | `18.1.3` | same |
| | `cmake` / `ninja` / `make` | `3.28.3` / `1.11.1` / `4.3` | `3.28.3` / `1.11.1` / `4.3` | same |
| | `conan` | `2.26.2` | **`2.34.0`** | minor ↑ |
| **Android** | `build-tools` | `33.0.2`, `34.0.0`, `35.0.0` | `33.0.2`, `34.0.0`, `35.0.0` | same |
| | `platform-tools` | `36.0.2` | **`37.0.1`** | major ↑ |
| | `platforms` | `android-34`, `android-35` | `android-34`, `android-35` | same |
| **Flutter** | `flutter` | `3.41.2` | **`3.50.0`** (Dart `3.14.0`, DevTools `2.61.0`) | +9 minor |
| **PHP / Ruby / .NET** | `php` | `8.3.6` (Jan 2026) | `8.3.6` (Oct 2026 rebuild) | rebuilt |
| | `composer` | `2.9.5` | **`2.11.2`** | minor ↑ |
| | `ruby` / `gem` | `3.2.3` / `3.4.20` | `3.2.3` / `3.4.20` | same |
| | `bundle` | `4.0.7` | **`4.1.0`** | minor ↑ |
| | `dotnet` SDKs | `8.0.124`, `10.0.103` | **`8.0.134`**, **`10.0.115`** | patch ↑ |
| **Docker & Browser** | `docker` / `dockerd` | `29.2.1` | **`29.10.0`** | minor ↑ |
| | `docker compose` | `v5.1.0` | **`v5.8.0`** | minor ↑ |
| | `google-chrome` | `145.0.7632.116` | **`158.0.8127.36`** | +13 major |
| | `playwright` | `1.58.0` | **`1.65.2`** | minor ↑ |
| **CLI Utilities** | `git` | `2.53.0` | **`2.56.1`** | minor ↑ |
| | `socat` | *(present)* | `1.8.0.0` (built `2026-07-03`) | — |
| | `curl` / `rg` / `jq` / `tmux` | `8.5.0` / *(apt)* / *(apt)* / *(apt)* | `8.5.0` / `14.1.0` / `1.7` / `3.4` | — |
| **Platform CLIs** | `gh` | *(absent)* | **`2.103.3`** | added |
| | Workspace CLIs (`gcalendar`, `gdocs`, `gdrive`, `gmail_go`, `gsheets`, `gslides`) | *(absent)* | **`cl/1047712747`** (`2026-12-18`) | added |
