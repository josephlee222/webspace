#!/usr/bin/env node
// Usage: node tools/gltf-validate/validate.mjs FILE.glb...
// Runs the Khronos glTF validator. Errors and warnings fail; infos and hints
// are printed. OMI_* extensions are reported as "unsupported" infos because
// the validator does not know them; the Godot import tests cover those.
import { readFile } from "node:fs/promises";
import validator from "gltf-validator";

const files = process.argv.slice(2);
if (files.length === 0) {
  console.error("usage: validate.mjs FILE.glb...");
  process.exit(2);
}

let failed = false;
for (const file of files) {
  const data = new Uint8Array(await readFile(file));
  const report = await validator.validateBytes(data, { maxIssues: 200 });
  const { numErrors, numWarnings, numInfos, messages } = report.issues;
  const info = report.info;
  console.log(
    `${numErrors || numWarnings ? "FAIL" : "ok  "} ${file}: ${numErrors} errors, ${numWarnings} warnings, ` +
      `${numInfos} infos; ${info.totalTriangleCount} triangles, ${info.drawCallCount} draw calls`,
  );
  for (const m of messages) {
    if (m.severity <= 1) console.log(`  - [${m.severity === 0 ? "error" : "warning"}] ${m.code} ${m.pointer}: ${m.message}`);
  }
  failed ||= numErrors > 0 || numWarnings > 0;
}
process.exit(failed ? 1 : 0);
