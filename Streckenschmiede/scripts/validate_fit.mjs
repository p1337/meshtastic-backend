import fs from "node:fs";
import { pathToFileURL } from "node:url";

const [sdkEntry, fitPath] = process.argv.slice(2);
if (!sdkEntry || !fitPath) {
  throw new Error("Usage: validate_fit.mjs <Garmin FIT SDK entry> <FIT file>");
}

const sdkURL = sdkEntry.startsWith("file:") ? sdkEntry : pathToFileURL(sdkEntry).href;
const { Decoder, Stream } = await import(sdkURL);
const bytes = Array.from(fs.readFileSync(fitPath));

let stream = Stream.fromByteArray(bytes);
if (!Decoder.isFIT(stream)) {
  throw new Error("Garmin FIT SDK did not recognize the generated file");
}

stream = Stream.fromByteArray(bytes);
let decoder = new Decoder(stream);
if (!decoder.isFIT() || !decoder.checkIntegrity()) {
  throw new Error("Garmin FIT SDK rejected FIT integrity or CRC");
}

stream = Stream.fromByteArray(bytes);
decoder = new Decoder(stream);
const { messages, errors } = decoder.read();
if (errors.length > 0) {
  throw new Error(`Garmin FIT SDK decode errors: ${errors.join("; ")}`);
}

function requireCount(name, expected) {
  const actual = messages[name]?.length ?? 0;
  if (actual !== expected) {
    throw new Error(`${name}: expected ${expected}, decoded ${actual}`);
  }
}

requireCount("fileIdMesgs", 1);
requireCount("eventMesgs", 4);
requireCount("recordMesgs", 3);
requireCount("lapMesgs", 2);
requireCount("sessionMesgs", 1);
requireCount("activityMesgs", 1);

const fileID = messages.fileIdMesgs[0];
const session = messages.sessionMesgs[0];
const firstRecord = messages.recordMesgs[0];
if (fileID.type !== "activity" || session.sport !== "cycling") {
  throw new Error("Decoded file is not a cycling activity");
}
if (session.numLaps !== 2 || firstRecord.heartRate !== 142 || firstRecord.cadence !== 87) {
  throw new Error("Decoded FIT summary or sensor samples differ from the source ride");
}
if (firstRecord.power !== 236 || Math.abs(firstRecord.enhancedSpeed - 7.25) > 0.001) {
  throw new Error("Decoded FIT power or speed differs from the source ride");
}

console.log("Official Garmin FIT SDK validated cycling activity, CRC, laps and sensors");
