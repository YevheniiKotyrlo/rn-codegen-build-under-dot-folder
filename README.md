# react-native's package builds copy Flow sources untransformed below a dot-folder

`packages/react-native-codegen/scripts/build.js` and `scripts/build/build.js` decide whether a source file is
JavaScript with `micromatch.isMatch(file, '**/*.js')` on its absolute path. micromatch's `**` does not match a path
segment that starts with a dot, so in a checkout below a dot-folder no source matches and each is copied as written,
Flow types included.

`./reproduce.sh` clones react-native's `main` (depth 1) twice, into `work/.dot/react-native` and
`work/plain/react-native`, and in each runs `yarn install`, `yarn build` in `packages/react-native-codegen` and the
root `yarn build`. For each clone it prints how many `src` `.js` files the codegen build logs as copied rather than
compiled, and how many built `.js` files in `packages/react-native-codegen/lib` and in the root build's `dist`
folders a CommonJS parse rejects (`check-js.cjs`, which parses each file the way Node loads it without running it).

It needs git, Node.js with Yarn 1 and GNU `timeout` (`gtimeout` on macOS). It exits 1 while a build below the
dot-folder leaves more files the parse rejects than the same build below none, 0 once both leave as many, and 2 when a
step fails before that check. `REPRO_REF=<branch or tag>` clones another ref than `main`; run it from a folder whose
path holds no dot-folder.

The `ReproducerApp/` folder is the template's and is not used.
