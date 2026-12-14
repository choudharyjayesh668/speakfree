import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import {
  access, constants, mkdir, mkdtemp, readFile, rm, stat, symlink, writeFile,
} from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import {
  appExecutable, bundleName, downloadArtifact, findInstalledApp, installApp, installationConfig, uninstallApp,
} from '../installer.mjs';

const cli = fileURLToPath(new URL('../bin/speakfree.mjs', import.meta.url));
const launcher = fileURLToPath(new URL('../bin/speakfree', import.meta.url));
const metadata = JSON.parse(await readFile(new URL('../package.json', import.meta.url), 'utf8'));
const payload = 'archive payload';
const artifact = {
  url: 'https://example.invalid/SpeakFree.zip',
  bytes: Buffer.byteLength(payload),
  sha256: createHash('sha256').update(payload).digest('hex'),
};

async function scratch(t) {
  const directory = await mkdtemp(join(tmpdir(), 'speakfree-dist-test-'));
  t.after(() => rm(directory, { recursive: true, force: true }));
  return directory;
}

test('CLI help and version run without a native app', () => {
  const version = execFileSync(process.execPath, [cli, '--version'], { encoding: 'utf8' });
  const help = execFileSync(process.execPath, [cli, '--help'], { encoding: 'utf8' });
  assert.equal(version, `${metadata.version}\n`);
  assert.match(help, /speakfree status/);
  assert.match(help, /speakfree doctor/);
  assert.match(help, /speakfree uninstall/);
  assert.match(help, /Gemini API key/);
  assert.doesNotMatch(help, /speakfree models/);
  assert.equal(execFileSync(launcher, ['--version'], { encoding: 'utf8' }), version);
});

test('CLI release version matches the native bundle version', { skip: process.platform !== 'darwin' }, () => {
  const info = fileURLToPath(new URL('../../scripts/Info.plist', import.meta.url));
  const version = execFileSync('/usr/bin/plutil', [
    '-extract', 'CFBundleShortVersionString', 'raw', '-o', '-', info,
  ], { encoding: 'utf8' });
  assert.equal(version.trim(), metadata.version);
});

test('legacy model commands are rejected without opening the app', { skip: process.platform !== 'darwin' }, () => {
  assert.throws(() => execFileSync(process.execPath, [cli, 'models', 'download'], {
    encoding: 'utf8', stdio: 'pipe',
  }), { status: 1, stderr: /Unknown command/ });
});

test('verify artifact after an HTTPS redirect', async t => {
  const archive = join(await scratch(t), 'app.zip');
  const requests = [];
  await downloadArtifact(artifact, archive, async url => {
    requests.push(url.href);
    return requests.length === 1
      ? new Response(null, { status: 302, headers: { location: '/objects/app.zip' } })
      : new Response(payload);
  });
  assert.deepEqual(requests, [artifact.url, 'https://example.invalid/objects/app.zip']);
  assert.equal(await readFile(archive, 'utf8'), payload);
});

test('reject mismatches, overflow, and insecure redirects', async t => {
  const archive = join(await scratch(t), 'app.zip');
  for (const rejected of ['different data!', 'truncated', payload + ' extra bytes']) {
    await assert.rejects(
      downloadArtifact(artifact, archive, async () => new Response(rejected)),
      /integrity verification failed|exceeds its expected size/,
    );
    await assert.rejects(access(archive), { code: 'ENOENT' });
  }
  await assert.rejects(downloadArtifact(artifact, archive, async () => new Response(null, {
    status: 302,
    headers: { location: 'http://example.invalid/objects/app.zip' },
  })), /must use HTTPS/);
});

test('a failed download preserves a preexisting file', async t => {
  const archive = join(await scratch(t), 'app.zip');
  await writeFile(archive, 'preexisting');
  await assert.rejects(
    downloadArtifact(artifact, archive, async () => new Response(payload)),
    { code: 'EEXIST' },
  );
  assert.equal(await readFile(archive, 'utf8'), 'preexisting');
});

test('missing release gives local-build instructions without altering Applications', async t => {
  const applications = join(await scratch(t), 'Applications');
  const config = { applications, key: 'darwin-arm64', nativeArchitecture: 'arm64' };
  await assert.rejects(
    installApp({ config, artifacts: {}, version: metadata.version }),
    /No SpeakFree release artifact is configured/,
  );
  assert.equal(await uninstallApp(config), false);
  await assert.rejects(access(applications), { code: 'ENOENT' });
});

async function signedFixture(directory, version, identifier = 'org.speakfree.app') {
  const bundle = join(directory, bundleName);
  await mkdir(join(bundle, 'Contents/MacOS'), { recursive: true });
  execFileSync('/usr/bin/clang', ['-x', 'c', '-o', appExecutable(bundle), '-'], {
    input: 'int main(void) { return 0; }\n',
    stdio: ['pipe', 'pipe', 'pipe'],
  });
  await writeFile(join(bundle, 'Contents/Info.plist'), `<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>${identifier}</string>
  <key>CFBundleExecutable</key><string>SpeakFree</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${version}</string>
</dict></plist>`);
  execFileSync('/usr/bin/codesign', ['--force', '--sign', '-', bundle], { stdio: 'pipe' });
  return bundle;
}

test('install, replace and uninstall a signed bundle while preserving data', {
  skip: process.platform !== 'darwin',
}, async t => {
  const directory = await scratch(t);
  const applications = join(directory, 'Applications');
  const config = { ...installationConfig(), applications };
  const options = { config, artifacts: {}, version: metadata.version };
  const legacyModels = join(directory, 'Application Support', 'SpeakFree', 'Models');
  await mkdir(legacyModels, { recursive: true });
  const data = join(legacyModels, 'legacy-model');
  const retainedData = 'previously downloaded model data';
  await writeFile(data, retainedData);
  const first = await signedFixture(join(directory, 'First Build'), '0.1.0');
  const foreign = await signedFixture(join(directory, 'Foreign Build'), metadata.version, 'org.example.app');
  const replacement = await signedFixture(join(directory, 'New Build'), metadata.version);
  const bundle = await installApp({ ...options, from: first });
  assert.equal(bundle, join(applications, bundleName));
  assert.equal(await findInstalledApp(config), bundle);
  assert.equal(await installApp(options), bundle);
  await assert.rejects(installApp({ ...options, from: replacement }), /Pass --replace/);
  await assert.rejects(
    installApp({ ...options, from: foreign, replace: true }),
    /unexpected bundle identity/,
  );
  assert.match(await readFile(join(bundle, 'Contents/Info.plist'), 'utf8'), /0\.1\.0/);
  assert.equal(await installApp({ ...options, from: replacement, replace: true }), bundle);
  assert.ok((await readFile(join(bundle, 'Contents/Info.plist'), 'utf8')).includes(
    `<string>${metadata.version}</string>`,
  ));
  assert.equal(await readFile(data, 'utf8'), retainedData);

  assert.equal(await uninstallApp(config), true);
  assert.equal(await uninstallApp(config), false);
  assert.equal(await findInstalledApp(config), undefined);
  assert.equal(await readFile(data, 'utf8'), retainedData);
});

test('uninstall refuses a symlink and resolves no files outside Applications', {
  skip: process.platform !== 'darwin',
}, async t => {
  const directory = await scratch(t);
  const applications = join(directory, 'Applications');
  await mkdir(applications);
  const actual = await signedFixture(join(directory, 'Build'), '0.1.0');
  await symlink(actual, join(applications, bundleName));
  await assert.rejects(uninstallApp({ applications }), /expected a SpeakFree application directory/i);
  await access(appExecutable(actual));
});

test('double-click installers and lifecycle scripts are executable and valid Bash', {
  skip: process.platform !== 'darwin',
}, async () => {
  const root = fileURLToPath(new URL('../..', import.meta.url));
  const scripts = [
    join(root, 'Install SpeakFree.command'),
    join(root, 'Uninstall SpeakFree.command'),
    join(root, 'scripts/install.sh'),
    join(root, 'scripts/uninstall.sh'),
    join(root, 'scripts/generate-icon.sh'),
    join(root, 'scripts/build-app.sh'),
  ];
  for (const script of scripts) {
    await access(script, constants.X_OK);
    const info = await stat(script);
    assert.ok((info.mode & 0o111) !== 0, `${script} must be executable`);
    execFileSync('/bin/bash', ['-n', script], { encoding: 'utf8' });
  }
});

test('application icon assets and Info.plist configuration are present', {
  skip: process.platform !== 'darwin',
}, async () => {
  const root = fileURLToPath(new URL('../..', import.meta.url));
  const icnsPath = join(root, 'distribution/assets/SpeakFree.icns');
  const logoPath = join(root, 'distribution/assets/Logo.png');
  const icns = await readFile(icnsPath);
  assert.equal(icns.subarray(0, 4).toString('utf8'), 'icns');
  await access(logoPath, constants.R_OK);
  assert.ok(metadata.files.includes('assets'));

  const info = fileURLToPath(new URL('../../scripts/Info.plist', import.meta.url));
  const iconFile = execFileSync('/usr/bin/plutil', [
    '-extract', 'CFBundleIconFile', 'raw', '-o', '-', info,
  ], { encoding: 'utf8' }).trim();
  const uiElement = execFileSync('/usr/bin/plutil', [
    '-extract', 'LSUIElement', 'raw', '-o', '-', info,
  ], { encoding: 'utf8' }).trim();
  assert.equal(iconFile, 'SpeakFree');
  assert.equal(uiElement, 'false');
});
