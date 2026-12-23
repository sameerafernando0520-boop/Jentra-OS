// Flutter's browser harness serves the package test directory at the web root.
// Stage the renderer from this Flutter SDK and the actual app's storage files
// there, including on Windows where CanvasKit URL separators can differ.
import { constants } from 'node:fs';
import { copyFile, mkdir, readFile, unlink } from 'node:fs/promises';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const root = fileURLToPath(new URL('../../', import.meta.url));
const sdk = process.env.FLUTTER_ROOT;
if (!sdk || !path.isAbsolute(sdk)) throw Error('Set FLUTTER_ROOT to the absolute Flutter SDK directory.');
const platform = path.join(root,'packages/jentra_platform');
const dart = path.join(sdk,'bin/cache/dart-sdk/bin', process.platform === 'win32' ? 'dart.exe' : 'dart');
const suites = {
  desktop: [platform,'desktop_browser_storage_test.dart'],
  employee: [path.join(root,'apps/jentra_employee'),'employee_storage_browser_test.dart'],
};

for (const suite of process.argv.length > 2 ? process.argv.slice(2) : Object.keys(suites)) {
  if (!Object.hasOwn(suites,suite)) throw Error('Choose desktop or employee.');
  const [cwd,test] = suites[suite];
  const files = new Map();
  async function stage(from, relative) {
    const to = path.join(cwd,'test',relative);
    await mkdir(path.dirname(to),{recursive:true});
    const original = await readFile(from);
    try {
      await copyFile(from,to,constants.COPYFILE_EXCL);
      files.set(to,original);
    } catch (error) {
      if (error.code !== 'EEXIST' || !(await readFile(to)).equals(original)) throw error;
    }
  }
  try {
    for (const file of ['canvaskit.js','canvaskit.wasm','chromium/canvaskit.js','chromium/canvaskit.wasm']) {
      await stage(path.join(sdk,'bin/cache/flutter_web_sdk/canvaskit',file),'canvaskit/'+file);
    }
    if (suite === 'desktop') {
      for (const file of ['sqlite3.wasm','drift_worker.js']) {
        await stage(path.join(platform,'assets/web',file),'assets/packages/jentra_platform/assets/web/'+file);
      }
    }
    await new Promise((resolve,reject) => {
      const child = spawn(dart,[
        '--packages='+path.join(sdk,'packages/flutter_tools/.dart_tool/package_config.json'),
        path.join(sdk,'bin/cache/flutter_tools.snapshot'),'test','--no-pub','--platform','chrome','test/'+test,'-r','expanded',
      ],{cwd,stdio:'inherit',windowsHide:true});
      child.once('error',reject);
      child.once('close',code => code === 0 ? resolve() : reject(Error(suite+' browser tests failed')));
    });
  } finally {
    for (const [file,original] of files) {
      if ((await readFile(file)).equals(original)) await unlink(file);
    }
  }
}
