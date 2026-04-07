"use strict";

const fs = require("fs");
const path = require("path");

const PROJECT_ROOT = path.resolve(__dirname, "..");
const DIST_ROOT = path.join(PROJECT_ROOT, "dist", "release");
const PLATFORM_TARGETS = [
  "windows-x86_64",
  "linux-x86_64",
  "macos-aarch64",
];

function copyDirectory(sourceDir, targetDir) {
  fs.mkdirSync(targetDir, { recursive: true });
  const entries = fs.readdirSync(sourceDir, { withFileTypes: true });
  for (const entry of entries) {
    const sourcePath = path.join(sourceDir, entry.name);
    const targetPath = path.join(targetDir, entry.name);
    if (entry.isDirectory()) {
      copyDirectory(sourcePath, targetPath);
    } else if (entry.isFile()) {
      fs.copyFileSync(sourcePath, targetPath);
    }
  }
}

function writeLauncherFiles(targetDir) {
  const jsLauncherPath = path.join(targetDir, "html-luau.js");
  const cmdLauncherPath = path.join(targetDir, "html-luau.cmd");
  const shLauncherPath = path.join(targetDir, "html-luau");

  fs.writeFileSync(
    jsLauncherPath,
    [
      "#!/usr/bin/env node",
      "\"use strict\";",
      "",
      "const { runHtmlLuau } = require(\"./src/cli\");",
      "",
      "runHtmlLuau(process.argv.slice(2)).catch((err) => {",
      "  console.error(`Error: ${err.message}`);",
      "  process.exit(1);",
      "});",
      "",
    ].join("\n"),
    "utf8"
  );

  fs.writeFileSync(
    cmdLauncherPath,
    [
      "@echo off",
      "setlocal",
      "node \"%~dp0html-luau.js\" %*",
      "",
    ].join("\r\n"),
    "utf8"
  );

  fs.writeFileSync(
    shLauncherPath,
    [
      "#!/usr/bin/env bash",
      "set -euo pipefail",
      "node \"$(dirname \"$0\")/html-luau.js\" \"$@\"",
      "",
    ].join("\n"),
    "utf8"
  );

  fs.chmodSync(jsLauncherPath, 0o755);
  fs.chmodSync(shLauncherPath, 0o755);
}

function main() {
  const nodeModulesPath = path.join(PROJECT_ROOT, "node_modules");
  if (!fs.existsSync(nodeModulesPath)) {
    throw new Error(
      "node_modules was not found. Run \"npm install\" before \"npm run release:prep\"."
    );
  }

  fs.rmSync(DIST_ROOT, { recursive: true, force: true });
  fs.mkdirSync(DIST_ROOT, { recursive: true });

  for (const target of PLATFORM_TARGETS) {
    const targetRoot = path.join(DIST_ROOT, target);
    fs.mkdirSync(targetRoot, { recursive: true });
    copyDirectory(path.join(PROJECT_ROOT, "src"), path.join(targetRoot, "src"));
    copyDirectory(nodeModulesPath, path.join(targetRoot, "node_modules"));
    fs.copyFileSync(path.join(PROJECT_ROOT, "package.json"), path.join(targetRoot, "package.json"));
    const lockFilePath = path.join(PROJECT_ROOT, "package-lock.json");
    if (fs.existsSync(lockFilePath)) {
      fs.copyFileSync(lockFilePath, path.join(targetRoot, "package-lock.json"));
    }

    const readmePath = path.join(PROJECT_ROOT, "README.md");
    if (fs.existsSync(readmePath)) {
      fs.copyFileSync(readmePath, path.join(targetRoot, "README.md"));
    }

    writeLauncherFiles(targetRoot);
  }

  console.log(`Prepared release payloads in ${DIST_ROOT}`);
}

main();
