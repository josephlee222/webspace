#!/usr/bin/env node
// Usage: node tools/gltf-validate/validate.mjs FILE.glb...
// Runs the Khronos glTF validator. Errors and warnings fail; infos and hints
// are printed. OMI_* extensions are reported as "unsupported" infos because
// the validator does not know them; the Godot import tests cover those.
//
// The validator (2.0.0-dev.3.10, the latest) does not read KTX2 images, so it
// warns about every image that tools/pack wrote for KHR_texture_basisu. Those
// two warnings are skipped for images whose mimeType is image/ktx2; instead
// this script checks that each such image starts with the KTX2 identifier.
import { readFile } from "node:fs/promises";
import validator from "gltf-validator";

const KTX2_ID = Uint8Array.from([0xab, 0x4b, 0x54, 0x58, 0x20, 0x32, 0x30, 0xbb, 0x0d, 0x0a, 0x1a, 0x0a]);
const KTX2_WARNINGS = new Set(["VALUE_NOT_IN_LIST", "IMAGE_UNRECOGNIZED_FORMAT"]);

// { json, bin } of a GLB, or null when it is not one.
function splitGlb(data) {
  const view = new DataView(data.buffer, data.byteOffset, data.byteLength);
  if (data.length < 20 || view.getUint32(0, true) !== 0x46546c67) return null;
  const jsonLen = view.getUint32(12, true);
  const json = JSON.parse(new TextDecoder().decode(data.subarray(20, 20 + jsonLen)));
  let bin = new Uint8Array(0);
  const at = 20 + jsonLen;
  if (at + 8 <= data.length && view.getUint32(at + 4, true) === 0x004e4942) {
    bin = data.subarray(at + 8, at + 8 + view.getUint32(at, true));
  }
  return { json, bin };
}

// Indices of KTX2 images, and problems found while checking their headers.
function ktx2Images(glb) {
  const indices = new Set();
  const problems = [];
  if (!glb) return { indices, problems };
  (glb.json.images ?? []).forEach((img, i) => {
    if (img.mimeType !== "image/ktx2") return;
    indices.add(i);
    const bv = glb.json.bufferViews?.[img.bufferView];
    if (!bv || (bv.buffer ?? 0) !== 0) {
      problems.push(`/images/${i}: KTX2 image is not in the GLB buffer`);
      return;
    }
    const bytes = glb.bin.subarray(bv.byteOffset ?? 0, (bv.byteOffset ?? 0) + bv.byteLength);
    if (bytes.length < KTX2_ID.length || KTX2_ID.some((b, k) => bytes[k] !== b)) {
      problems.push(`/images/${i}: data is not a KTX2 file`);
    }
  });
  return { indices, problems };
}

const files = process.argv.slice(2);
if (files.length === 0) {
  console.error("usage: validate.mjs FILE.glb...");
  process.exit(2);
}

let failed = false;
for (const file of files) {
  const data = new Uint8Array(await readFile(file));
  const report = await validator.validateBytes(data, { maxIssues: 200 });
  const ktx2 = ktx2Images(splitGlb(data));
  const skipped = (m) => {
    const hit = /^\/images\/(\d+)/.exec(m.pointer ?? "");
    return m.severity === 1 && KTX2_WARNINGS.has(m.code) && hit && ktx2.indices.has(Number(hit[1]));
  };
  const issues = report.issues.messages.filter((m) => m.severity <= 1 && !skipped(m));
  const errors = issues.filter((m) => m.severity === 0).length + ktx2.problems.length;
  const warnings = issues.length - (errors - ktx2.problems.length);
  const info = report.info;
  console.log(
    `${errors || warnings ? "FAIL" : "ok  "} ${file}: ${errors} errors, ${warnings} warnings, ` +
      `${report.issues.numInfos} infos; ${info.totalTriangleCount} triangles, ${info.drawCallCount} draw calls` +
      (ktx2.indices.size ? `, ${ktx2.indices.size} KTX2 images` : ""),
  );
  for (const p of ktx2.problems) console.log(`  - [error] ${p}`);
  for (const m of issues) {
    console.log(`  - [${m.severity === 0 ? "error" : "warning"}] ${m.code} ${m.pointer}: ${m.message}`);
  }
  failed ||= errors > 0 || warnings > 0;
}
process.exit(failed ? 1 : 0);
