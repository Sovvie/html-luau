"use strict";

/**
 * Push dist/artifacts/*.zip to a GitHub Release for the given tag.
 * Creates the release if it does not exist yet (tag must exist on the remote).
 * Requires GitHub CLI: https://cli.github.com/
 *
 * Usage:
 *   npm run release:prep
 *   npm run release:zip
 *   npm run release:publish -- v0.1.0
 */

const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");

const ARTIFACTS_DIR = path.resolve(__dirname, "..", "dist", "artifacts");

function ghReleaseExists(tag) {
  try {
    execFileSync("gh", ["release", "view", tag, "--json", "tagName"], {
      stdio: ["ignore", "pipe", "pipe"],
    });
    return true;
  } catch {
    return false;
  }
}

function main() {
  const tag = process.argv[2] || process.env.GITHUB_REF_NAME;
  if (!tag || !String(tag).trim()) {
    console.error("Usage: node scripts/publish-release.js <tag>");
    console.error("Example: node scripts/publish-release.js v0.1.0");
    process.exit(1);
  }

  const normalized = String(tag).trim().startsWith("v")
    ? String(tag).trim()
    : `v${String(tag).trim()}`;

  if (!fs.existsSync(ARTIFACTS_DIR)) {
    console.error(`Missing ${ARTIFACTS_DIR}. Run npm run release:zip first.`);
    process.exit(1);
  }

  const zips = fs
    .readdirSync(ARTIFACTS_DIR)
    .filter((name) => name.endsWith(".zip"))
    .map((name) => path.join(ARTIFACTS_DIR, name));

  if (zips.length === 0) {
    console.error(`No .zip files in ${ARTIFACTS_DIR}.`);
    process.exit(1);
  }

  if (ghReleaseExists(normalized)) {
    execFileSync(
      "gh",
      ["release", "upload", normalized, ...zips, "--clobber"],
      { stdio: "inherit" }
    );
  } else {
    execFileSync(
      "gh",
      [
        "release",
        "create",
        normalized,
        ...zips,
        "--generate-notes",
        "--title",
        `html-luau ${normalized}`,
      ],
      { stdio: "inherit" }
    );
  }
}

main();
