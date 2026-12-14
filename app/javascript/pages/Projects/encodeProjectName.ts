// js-from-routes strips literal parentheses as optional route syntax.
export function encodeProjectName(name: string): string {
  return encodeURIComponent(name).replaceAll("(", "%28").replaceAll(")", "%29");
}
