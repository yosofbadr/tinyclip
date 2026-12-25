import type { Target } from "./targets.ts";

export function convertURL(videos: string[], target: Target, options?: { keep?: boolean }): string {
  const limit = typeof target === "number" ? `max=${target}` : `for=${encodeURIComponent(target.id)}`;
  const keep = options?.keep === undefined ? "" : `&keep=${options.keep}`;
  return `tinyclip://convert?${fileQuery(videos)}&${limit}${keep}`;
}

export function openURL(videos: string[]): string {
  return `tinyclip://open?${fileQuery(videos)}`;
}

// Not URLSearchParams: it writes a space as "+", which the app would read as a plus sign.
function fileQuery(videos: string[]): string {
  return videos.map((path) => `file=${encodeURIComponent(path)}`).join("&");
}
