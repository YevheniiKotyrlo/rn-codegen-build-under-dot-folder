// Parses every .js file below the folders given, and each file given, as CommonJS, the way Node loads them, without running any of them.
// Prints how many it read and how many it rejects, with the first rejection's file, line and message.
// Usage: node check-js.cjs <root> <folder or file> [...]   (relative to <root>, printed as given)
'use strict';
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const [root, ...folders] = process.argv.slice(2);
let read = 0;
const rejected = [];
const parse = relative => {
  read += 1;
  try {
    vm.compileFunction(
      fs.readFileSync(path.join(root, relative), 'utf8'),
      ['exports', 'require', 'module', '__filename', '__dirname'],
      {filename: relative},
    );
  } catch (error) {
    const line = /:(\d+)\n/.exec(String(error.stack))?.[1] ?? '?';
    rejected.push(`${relative}:${line}: ${error.name}: ${error.message}`);
  }
};
const walk = folder => {
  if (!fs.statSync(path.join(root, folder)).isDirectory()) {
    parse(folder);
    return;
  }
  for (const entry of fs.readdirSync(path.join(root, folder), {withFileTypes: true})) {
    const relative = path.posix.join(folder, entry.name);
    if (entry.isDirectory()) {
      walk(relative);
    } else if (entry.name.endsWith('.js')) {
      parse(relative);
    }
  }
};
for (const folder of folders) {
  walk(folder);
}
console.log(`${folders.join(', ')}: ${read} .js files, ${rejected.length} rejected by a CommonJS parse`);
if (rejected.length > 0) {
  console.log(`  first: ${rejected.sort()[0]}`);
}
process.exitCode = read === 0 ? 2 : 0;
