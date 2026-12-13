import { readFile, readdir, mkdir, copyFile, writeFile } from 'node:fs/promises';
import { createHash } from 'node:crypto';
import path from 'node:path';
import { parseArgs } from 'node:util';
import { renderHostingFile, resolveProjectRef, supabaseOrigin } from '../web-hosting/hosting-config.mjs';
// The target is always named: --environment development, or --environment
// production --project-ref <ref>. Hosting allows only that project's origins.
const { values, positionals: args } = parseArgs({ allowPositionals: true, options: { environment: { type: 'string' }, 'project-ref': { type: 'string' } } });
const target = { environment: values.environment, projectRef: values['project-ref'] };
const projectRef = resolveProjectRef(target);
const hostingConfig = await renderHostingFile('sales', target);
const root = process.cwd();
const source = path.resolve(root,args[1] || 'apps/jentra_sales/build/web');
const out = path.resolve(root,args[0] || 'build/sales-release/hosting');
if (!out.startsWith(path.join(root,'build','sales-release')+path.sep)) throw Error('STAGE_MUST_BE_NEW_RELEASE_DIRECTORY');
// The compiled app must call the same project the Hosting CSP allows.
const program=(await readFile(path.join(source,'main.dart.js'))).toString('utf8');
const origins=new Set([...program.matchAll(/https:\/\/[a-z0-9-]+\.supabase\.co/gi)].map(match=>match[0]));
if(origins.size!==1||!origins.has(supabaseOrigin(projectRef))) throw Error('BUILD_PROJECT_MISMATCH');
await mkdir(out, {recursive:false});
await mkdir(path.join(out,'public'));
const files = [];
async function copy(directory='') {
  for (const entry of await readdir(path.join(source,directory),{withFileTypes:true})) {
    const file = [directory,entry.name].filter(Boolean).join('/');
    if(file === '.last_build_id' || file === 'flutter_service_worker.js' || file.endsWith('.symbols')) continue;
    if (/(^|\/)(\.|node_modules)|\.map$|\.env|firebase-adminsdk|service.account/i.test(file)) throw Error('UNEXPECTED_PUBLIC_FILE');
    if (entry.isDirectory()) { await mkdir(path.join(out,'public',file)); await copy(file); }
    else if (entry.isFile()) {
      const bytes=await readFile(path.join(source,file));
      // Supabase's client SDK contains the literal prefix in key validation.
      // Reject credential values while allowing that bare SDK marker.
      if (/sb_secret_[A-Za-z0-9_-]{16,}/.test(bytes.toString('utf8')) || bytes.includes(Buffer.from('-----BEGIN PRIVATE KEY-----'))) throw Error('PRIVILEGED_MATERIAL_REFUSED');
      await copyFile(path.join(source,file),path.join(out,'public',file));
      files.push({path:file,size:bytes.length,sha256:createHash('sha256').update(bytes).digest('hex')});
    } else throw Error('REGULAR_FILES_ONLY');
  }
}
await copy();
const downloadRoot = path.resolve(root,args[2] || 'dist/Jentra-Sales-0.1.0-1-Development');
if(!downloadRoot.startsWith(path.join(root,'dist')+path.sep)) throw Error('EXPECTED_DIST_RELEASE');
const metadata=args[2]?JSON.parse((await readFile(path.join(downloadRoot,'release.json'),'utf8')).replace(/^\uFEFF/,'')):
 {name:'Jentra Sales',version:'0.1.0+1',channel:'development',mode:'interactive-preview',liveSalesEnabled:false,
 apkFilename:'Jentra-Sales-0.1.0-1-Development.apk',archiveFilename:'Jentra-Sales-0.1.0-1-Development-APK.zip'};
if(metadata.name!=='Jentra Sales'||!/^\d+\.\d+\.\d+\+\d+$/.test(metadata.version)||metadata.liveSalesEnabled!==false) throw Error('REVIEWED_RELEASE_METADATA_REQUIRED');
for(const name of [metadata.apkFilename,metadata.archiveFilename]) if(typeof name!=='string'||path.basename(name)!==name) throw Error('INVALID_DOWNLOAD_PATH');
await mkdir(path.join(out,'public','downloads'));
// Spark Hosting excludes direct executable uploads; deliver the verified APK
// through the existing ZIP handoff. The local APK remains a separate artifact.
for (const name of [metadata.archiveFilename,'checksums.sha256','READ-ME.txt']) {
  const bytes=await readFile(path.join(downloadRoot,name));
  const relative=`downloads/${name}`;
  await copyFile(path.join(downloadRoot,name),path.join(out,'public',relative));
  files.push({path:relative,size:bytes.length,sha256:createHash('sha256').update(bytes).digest('hex')});
}
await writeFile(path.join(out,'firebase.json'),hostingConfig,{flag:'wx'});
await copyFile(path.join(root,'tools/sales-web','.firebaserc'),path.join(out,'.firebaserc'));
await writeFile(path.join(out,'public','version.json'),JSON.stringify(metadata)+'\n');
const versionIndex = files.findIndex(file=>file.path==='version.json');
if(versionIndex>=0) files.splice(versionIndex,1);
const version=await readFile(path.join(out,'public','version.json'));
files.push({path:'version.json',size:version.length,sha256:createHash('sha256').update(version).digest('hex')});
files.sort((a,b)=>a.path.localeCompare(b.path));
await writeFile(path.join(out,'public-manifest.json'),JSON.stringify({site:'jentra-os-sales',project:'jentra-os',environment:target.environment,supabaseProjectRef:projectRef,files},null,2)+'\n');
console.log(JSON.stringify({releaseDirectory:out,environment:target.environment,projectRef,files:files.length}));
