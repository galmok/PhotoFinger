import fs from "node:fs";
import path from "node:path";
import process from "node:process";
import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const toolsDir = path.dirname(fileURLToPath(import.meta.url));
const html = fs.readFileSync(path.join(toolsDir, "pfedit.html"), "utf8");
const source = html.match(/\/\/ PFEDIT_CORE_BEGIN([\s\S]*?)\/\/ PFEDIT_CORE_END/)[1];
const PFEdit = new Function(source + "; return PFEdit;")();

const pf1 = process.argv[2]
  ? fs.readFileSync(process.argv[2], "utf8")
  : execFileSync("lua", ["print_pf1.lua"], {
      cwd: toolsDir,
      encoding: "utf8",
      env: {
        ...process.env,
        LIBSTUB: "../Libs/LibStub/LibStub.lua",
        LIBCOMPRESS: "../Libs/LibCompress/LibCompress.lua",
        PHOTOFINGER: "..",
      },
    });

const parsed = PFEdit.parseImportText(pf1);
const reText = PFEdit.toImportText(parsed.image, parsed.desc);
const bytes = PFEdit.serializeImage(parsed.image);

const small = new Uint8ClampedArray([
  255, 0, 0, 255,
  0, 0, 0, 0,
  0, 255, 0, 255,
  0, 0, 255, 255,
]);
const pal8 = PFEdit.imageDataToCard(2, 2, small, "pal8", 4);
const pal8Text = PFEdit.toImportText(pal8, "small");
const pal8Parsed = PFEdit.parseImportText(pal8Text);
const pal4 = PFEdit.imageDataToCard(2, 2, small, "pal4", 4);
const pal4Parsed = PFEdit.parseImportText(PFEdit.toImportText(pal4, ""));
const rgb = PFEdit.imageDataToCard(2, 2, small, "rgb24", 0);
const rgbParsed = PFEdit.parseImportText(PFEdit.toImportText(rgb, ""));

const checks = [
  ["parsed dimensions", parsed.image.w === 32 && parsed.image.h === 32],
  ["format matches header", parsed.image.fmt === "rgb24"],
  ["description matches", parsed.desc === "PhotoFinger test card 32x32"],
  ["roundtrip text has PF1 header", reText.startsWith("PF1 ")],
  ["roundtrip parses", !!PFEdit.parseImportText(reText)],
  ["checksum stable", PFEdit.crc32Hex(bytes) === parsed.meta.sum],
  ["header sum matches", parsed.meta.sum === "d0dfaf80"],
  ["plan sum matches", parsed.meta.dsum === "6348d19f"],
  ["plan encode newline", PFEdit.planEncode("a\nb") === "a\\nb"],
  ["plan decode newline", PFEdit.planDecode("a\\nb") === "a\nb"],
  ["pal8 palette", pal8.palette.length === 9],
  ["pal8 transparency", pal8.pixels[1] === 0],
  ["pal8 roundtrip", pal8Parsed.image.fmt === "pal8" && pal8Parsed.desc === "small"],
  ["pal4 roundtrip", pal4Parsed.image.fmt === "pal4" && pal4Parsed.image.palette.length === 9],
  ["pal4 transparency", pal4.pixels[0] >>> 4 !== 0 && (pal4.pixels[0] & 0x0F) === 0],
  ["rgb transparent black", rgb.pixels[3] === 0 && rgb.pixels[4] === 0 && rgb.pixels[5] === 0],
  ["rgb roundtrip", rgbParsed.image.fmt === "rgb24" && rgbParsed.desc === ""],
  ["size select exists", html.includes('id="sizeSelect"')],
  ["description input exists", html.includes('id="descriptionInput"')],
  ["save PF1 button exists", html.includes('id="savePf1Button"')],
  ["merged image save button exists", html.includes('id="saveImageButton"')],
  ["Read PF1 button exists", html.includes(">Read PF1<")],
  ["Load PF1 button exists", html.includes(">Load PF1<")],
  ["convert button removed", !html.includes('id="convertImageButton"')],
  ["uses save dialog", html.includes("showSaveFilePicker")],
  ["save dialog offers image formats", html.includes("IMAGE_SAVE_TYPES")],
  ["PF1 read clears save name", html.includes('state.sourceName = "";')],
  ["description included in PF1", PFEdit.toImportText(rgb, "hello").includes("dlen=5")],
];

for (const match of html.matchAll(/<script>([\s\S]*?)<\/script>/g)) {
  try {
    new Function(match[1]);
    checks.push([`script parses ${checks.length}`, true]);
  } catch (err) {
    checks.push([`script parses: ${err.message}`, false]);
  }
}

for (const match of html.matchAll(/\$\("([^"]+)"\)/g)) {
  checks.push([`element ${match[1]} exists`, html.includes(`id="${match[1]}"`)]);
}

let bad = 0;
for (const [name, ok] of checks) {
  if (!ok) {
    bad++;
    console.error("FAIL", name);
  }
}
if (bad) process.exit(1);
console.log("pfedit core checks passed");
