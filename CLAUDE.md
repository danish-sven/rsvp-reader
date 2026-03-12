# RSVP Reader — Installation Guide

A native macOS menu bar speed reader using RSVP (Rapid Serial Visual Presentation).

## What It Does

- Lives in the menu bar (no Dock icon)
- Global hotkey (default: Option+R) reads clipboard word-by-word with ORP highlighting
- Tables, code blocks, and structured content shown as static cards
- File paths and URLs auto-scale and center for readability
- Adjustable WPM, skip distance, and hotkey — all persisted

## Requirements

- macOS (Apple Silicon or Intel)
- Xcode Command Line Tools (`xcode-select --install`)

## Install

```bash
make install
```

This compiles the Swift source, code-signs it, bundles the `.app`, and copies it to `/Applications/RSVP Reader.app`.

## Optional: Start on Login

```bash
make autostart
```

## Usage

1. Open **RSVP Reader** from Spotlight or Applications
2. Copy text with **Cmd+C**
3. Press **Option+R** (or your configured hotkey)
4. Controls during reading:
   - **Space** — pause/resume
   - **Left/Right arrows** — skip back/forward
   - **Up/Down arrows** — adjust speed
   - **Escape** — close
   - On table/code cards: **any key** to continue, **left arrow** to go back

## Settings

Click the menu bar icon → **Settings** to:
- Change the global hotkey
- Adjust skip distance (words per arrow press)
- WPM is saved automatically between sessions

## Uninstall

```bash
make uninstall
```

## Troubleshooting

- **Build fails**: Run `xcode-select --install` to install Command Line Tools
- **"RSVP Reader" is damaged**: Run `xattr -cr "/Applications/RSVP Reader.app"` to clear quarantine flags
