#!/usr/bin/env node
"use strict";

const { runHtmlLuau } = require("../src/cli");

runHtmlLuau(process.argv.slice(2)).catch((err) => {
  console.error(`Error: ${err.message}`);
  process.exit(1);
});
