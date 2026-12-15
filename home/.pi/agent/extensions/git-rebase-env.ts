import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

export default function (_pi: ExtensionAPI) {
  process.env.GIT_EDITOR = "cat";
  process.env.GIT_SEQUENCE_EDITOR = "cat";
}
