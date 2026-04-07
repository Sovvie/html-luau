# HTML-Luau

Standalone repository for the `html-luau` compiler used by Sof.

This repo exists so HTML-to-Luau can be developed and released independently.

## Features

- Compile HTML into Luau UI creation modules
- Parse inline CSS and `<style>` blocks
- Optional image upload pipeline (`--upload-images`)
- Persistent image cache support (`--image-cache`)
- CLI watch mode

## Local Development

```powershell
npm install
npm run smoke
```

Run CLI directly:

```powershell
node .\bin\html-luau.js <path-to-html> [output]
```

## Release Artifacts for Sof/Rokit

This repository is intended to be consumed through GitHub Releases.

`npm run release:prep` creates platform payload directories under:

`dist/release/<platform>/`

Expected platform folder names:

- `windows-x86_64`
- `linux-x86_64`
- `macos-aarch64`

The GitHub Actions release workflow zips each payload and uploads assets named:

`html-luau-<version>-<platform>.zip`

## Sof Install Integration

Add this tool in the consuming project's `sof.toml`:

```toml
[tools]
html-luau = "<owner>/HTML-Luau@<version>"
```

Then run:

```powershell
sof run install
```

Sof delegates tool installation to Rokit, which pulls tool artifacts from GitHub Releases.
