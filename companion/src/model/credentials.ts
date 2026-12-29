const secretLiteral = /-----BEGIN\b|\b(?:sk-|sk_(?:live|test)_|rk_(?:live|test)_|gh[pousr]_|github_pat_|glpat-|npm_|pypi-|AKIA|ASIA|AIza|ya29\.|SG\.|xox[baprs]-|eyJ)/;
const credentialUrl = /[a-z][a-z0-9+.-]*:\/\/[^/\s:@]*:[^/\s@]+@/i;

export const hasCredential = (line: string) => secretLiteral.test(line) || (line.includes("@") && credentialUrl.test(line));
