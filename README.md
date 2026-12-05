# Ascension for Mac

A macOS menu bar focus timer with goals, a journal, insights, a desktop widget, and a read-only MCP server.

## Requirements

- macOS 26 or newer
- Xcode Command Line Tools (`xcode-select --install`)

## Download & Install

Run this command in Terminal to download the package, build `Ascension.app`, install it to `/Applications`, and launch it:

```bash
curl -fsSL https://raw.githubusercontent.com/Girdhar2007/AscensionForMac/main/install.sh | bash
```

### Options

Install to a custom folder or skip auto-launching:

```bash
curl -fsSL https://raw.githubusercontent.com/Girdhar2007/AscensionForMac/main/install.sh | bash -s -- --dir ~/Applications --no-launch
```

## Build from a Local Clone

```bash
git clone https://github.com/Girdhar2007/AscensionForMac.git
cd AscensionForMac
./scripts/build-app.sh --install
```
