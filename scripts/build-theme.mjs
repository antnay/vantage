#!/usr/bin/env node
// Compile every non-partial SCSS entry in the theme's assets/stylesheets to
// build/css, and stamp the version from VERSION into build/js/theme.js.
// Usage: node scripts/build-theme.mjs [--check]   (--check: fail if build/ is stale)
//
// Adapted from the upstream Vantage build (BSD-2-Clause, Ox1d3x3) for this
// private fork's plugin layout.
import * as sass from 'sass';
import { readdirSync, readFileSync, writeFileSync, mkdirSync, existsSync } from 'node:fs';
import { join, dirname, basename } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const theme = join(root, 'plugins/www/os-theme-vantage/src/opnsense/www/themes/vantage');
const src = join(theme, 'assets/stylesheets');
const out = join(theme, 'build/css');
const check = process.argv.includes('--check');

const banner = '/* Vantage theme for OPNsense — generated from assets/stylesheets, do not edit. */\n';
mkdirSync(out, { recursive: true });

let stale = [];

// version stamp in theme.js
const version = readFileSync(join(theme, 'VERSION'), 'utf8').trim();
const themeJs = join(theme, 'build/js/theme.js');
const js = readFileSync(themeJs, 'utf8');
if (!/var VERSION = '[^']*';/.test(js)) {
  console.error('build/js/theme.js has no "var VERSION = \'...\';" line');
  process.exit(1);
}
const stamped = js.replace(/var VERSION = '[^']*';/, `var VERSION = '${version}';`);
if (check) {
  if (stamped !== js) stale.push('js/theme.js (version)');
} else if (stamped !== js) {
  writeFileSync(themeJs, stamped);
  console.log(`stamped theme.js with ${version}`);
}

for (const file of readdirSync(src).filter(f => f.endsWith('.scss') && !f.startsWith('_')).sort()) {
  const name = basename(file, '.scss');
  const result = sass.compile(join(src, file), {
    style: 'compressed',
    loadPaths: [src],
    silenceDeprecations: ['import', 'global-builtin', 'slash-div', 'color-functions', 'if-function'],
    logger: { warn: (msg, opts) => { if (!opts.deprecation) { console.warn(`[${file}] ${msg}`); } } },
  });
  // @charset must come first; strip sass's BOM/charset then re-add ours.
  const body = result.css.replace(/^﻿/, '').replace(/^@charset "UTF-8";\s*/, '');
  const css = '@charset "UTF-8";\n' + banner + body + '\n';
  if (css.indexOf('﻿') !== -1) {
    console.error(`[${file}] unexpected byte-order mark in output`);
    process.exit(1);
  }
  const target = join(out, `${name}.css`);
  if (check) {
    if (!existsSync(target) || readFileSync(target, 'utf8') !== css) stale.push(`${name}.css`);
  } else {
    writeFileSync(target, css);
    console.log(`built ${name}.css (${(css.length / 1024).toFixed(1)} KiB)`);
  }
}

if (check && stale.length) {
  console.error('stale build artifacts: ' + stale.join(', '));
  process.exit(1);
}
console.log(check ? 'build is up to date' : 'done');
