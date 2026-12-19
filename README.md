# PearchHA

A native macOS menu bar app for Home Assistant.

**[Product site and user documentation](https://yunabraska.github.io/pearch_ha/)**

[![CI](https://github.com/YunaBraska/pearch_ha/actions/workflows/build-pr.yml/badge.svg)](https://github.com/YunaBraska/pearch_ha/actions/workflows/build-pr.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![macOS 13+](https://img.shields.io/badge/macOS-13%2B-blue)](https://developer.apple.com/macos/)

| Drop-down panel | History detail | Settings |
| --- | --- | --- |
| ![Rooms, sensors and controls in the drop-down panel](docs/images/panel.png) | ![Entity history detail](docs/images/history.png) | ![Settings window](docs/images/settings.png) |

## Features

- Configurable menu bar values and gauges, with a panel grouped by room.
- Optional read-only CPU, memory, battery and thermal readings under **This Mac**,
  available without Home Assistant, with English and German labels.
- Optional live updates while the panel is open, or cheaper timed refreshes.
- History previews and on-demand detail for hour, day, week, and month.
- Capability-derived native controls and custom Home Assistant service actions.
  See the [supported domains](docs/HA_API.md#domains).
- Per-entity icons, units, thresholds, chart ranges, linked averages, and layout.
- Browser sign-in or token auth, Keychain session restore, and address fallback.

## Requirements

- macOS 13 or newer.
- A reachable Home Assistant instance for connected-device features.

## Run it

With Xcode:

```sh
open PearchHA.xcodeproj
```

For command-line builds, signing, and contributions, see [CONTRIBUTING.md](CONTRIBUTING.md).
On macOS, use `make build`, `make test`, `make run`, `make check` (full local checks) or `make package` (local package only).
Run `make check` in an isolated desktop session because it opens native windows.

## Developer documentation

The [developer documentation index](docs/README.md) links architecture, API behavior, decisions,
verification, and the remaining release work.

## Repo layout

```text
pearch_ha/
|- Package.swift
|- PearchHA.xcodeproj
|- Sources/
|- Tests/
|- Fixtures/
`- docs/
```
