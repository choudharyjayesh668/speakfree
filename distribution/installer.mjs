import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { constants, createWriteStream } from 'node:fs';
import {
  access, lstat, mkdir, mkdtemp, realpath, rename, rm, rmdir,
} from 'node:fs/promises';
import { homedir, tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { Readable, Transform } from 'node:stream';
import { pipeline } from 'node:stream/promises';

export const bundleName = 'SpeakFree.app';
const bundleID = 'org.speakfree.app';
const executablePath = 'Contents/MacOS/SpeakFree';
const tools = {
  architecture: '/usr/sbin/sysctl',
  archive: '/usr/bin/ditto',
  codesign: '/usr/bin/codesign',
  lipo: '/usr/bin/lipo',
  plist: '/usr/bin/plutil',
  gatekeeper: '/usr/sbin/spctl',
  policy: '/usr/bin/syspolicy_check',
  quarantine: '/usr/bin/xattr',
};

function tool(command, args) {
  const result = spawnSync(command, args, { encoding: 'utf8' });
  if (result.error || result.status !== 0) {
    const details = result.stderr?.trim() || result.stdout?.trim() || result.error?.message;
    throw new Error(`${command.split('/').pop()} failed${details ? `: ${details}` : ''}`);
  }
  return result.stdout.trim();
}

export function installationConfig() {
  if (process.platform !== 'darwin') {
    throw new Error('SpeakFree currently supports macOS only.');
  }
  const architecture = spawnSync(tools.architecture, ['-n', 'hw.optional.arm64'], {
    encoding: 'utf8',
  }).stdout?.trim() === '1' ? 'arm64' : process.arch;
  if (architecture !== 'arm64' && architecture !== 'x64') {
    throw new Error(`Unsupported Mac architecture: ${architecture}`);
  }
  return {
    key: `darwin-${architecture}`,
    nativeArchitecture: architecture === 'x64' ? 'x86_64' : architecture,
    applications: join(homedir(), 'Applications'),
  };
}

export function appExecutable(bundle) {
  return join(bundle, executablePath);
}

async function installExists(path) {
  try {
    await lstat(path);
    return true;
  } catch (error) {
    if (error.code === 'ENOENT') return false;
    throw error;
  }
}

async function identify(bundle) {
  if (!(await lstat(bundle)).isDirectory()) {
    throw new Error(`Expected a SpeakFree application directory at ${bundle}`);
  }
  const plist = join(bundle, 'Contents/Info.plist');
  const extract = key => tool(tools.plist, ['-extract', key, 'raw', '-o', '-', plist]);
  if (extract('CFBundleIdentifier') !== bundleID || extract('CFBundleExecutable') !== 'SpeakFree') {
    throw new Error(`The application at ${bundle} has an unexpected bundle identity.`);
  }
  return extract('CFBundleShortVersionString');
}

async function checkBundle(bundle, architecture, releaseVersion) {
  const version = await identify(bundle);
  if (releaseVersion && version !== releaseVersion) {
    throw new Error(`The app version ${version} does not match CLI version ${releaseVersion}.`);
  }
  const executable = appExecutable(bundle);
  if (!(await lstat(executable)).isFile()) throw new Error('The app executable is not a regular file.');
  await access(executable, constants.X_OK);
  tool(tools.lipo, [executable, '-verify_arch', architecture]);
  tool(tools.codesign, ['--verify', '--deep', '--strict', '-R', `=identifier "${bundleID}"`, bundle]);
  if (releaseVersion) {
    if (await installExists(tools.policy)) {
      tool(tools.policy, ['distribution', bundle]);
    } else {
      tool(tools.gatekeeper, ['--assess', '--type', 'exec', bundle]);
    }
  }
}

function httpsURL(value) {
  const url = new URL(value);
  if (url.protocol !== 'https:' || url.username || url.password) {
    throw new Error('Release artifact URLs must use HTTPS without credentials.');
  }
  return url;
}

export async function downloadArtifact(artifact, archive, request = fetch) {
  if (!artifact || !Number.isSafeInteger(artifact.bytes) || artifact.bytes < 1 ||
      !/^[\da-f]{64}$/i.test(artifact.sha256 ?? '')) {
    throw new Error('The release artifact manifest has invalid integrity metadata.');
  }
  let url = httpsURL(artifact.url);
  const signal = AbortSignal.timeout(10 * 60 * 1000);
  let response;
  for (let step = 0; step <= 5; step += 1) {
    response = await request(url, { redirect: 'manual', signal });
    if (![301, 302, 303, 307, 308].includes(response.status)) break;
    await response.body?.cancel();
    const location = response.headers.get('location');
    if (!location || step === 5) throw new Error('The app download could not follow the redirect.');
    url = httpsURL(new URL(location, url));
  }
  if (response.status !== 200 || !response.body) {
    await response.body?.cancel();
    throw new Error(`App download failed with HTTP ${response.status}.`);
  }

  const hash = createHash('sha256');
  let bytes = 0;
  const verify = new Transform({
    transform(chunk, _, callback) {
      bytes += chunk.length;
      if (bytes > artifact.bytes) {
        callback(new Error('The app archive exceeds its expected size.'));
        return;
      }
      hash.update(chunk);
      callback(null, chunk);
    },
  });
  let created = false;
  const destination = createWriteStream(archive, { flags: 'wx', mode: 0o600 });
  destination.once('open', () => { created = true; });
  try {
    await pipeline(Readable.fromWeb(response.body), verify, destination, { signal });
    if (bytes !== artifact.bytes || hash.digest('hex') !== artifact.sha256.toLowerCase()) {
      throw new Error('App archive integrity verification failed.');
    }
  } catch (error) {
    if (created) await rm(archive, { force: true });
    throw error;
  }
}

function noArtifact(key) {
  return new Error(
    `No SpeakFree release artifact is configured for ${key}. ` +
    'Build SpeakFree locally and run speakfree install --from /path/to/SpeakFree.app.',
  );
}

async function withInstallationLock(applications, operation) {
  const lock = join(applications, '.speakfree-install.lock');
  try {
    await mkdir(lock, { mode: 0o700 });
  } catch (error) {
    if (error.code === 'EEXIST') {
      throw new Error(`Another SpeakFree install or uninstall is in progress (${lock}).`);
    }
    throw error;
  }
  try {
    return await operation();
  } finally {
    await rmdir(lock);
  }
}

export async function findInstalledApp(config) {
  const bundle = join(config.applications, bundleName);
  if (!(await installExists(bundle))) return undefined;
  await checkBundle(bundle, config.nativeArchitecture);
  return bundle;
}

export async function installApp({ config, artifacts, version, from, replace = false }) {
  const destination = join(config.applications, bundleName);
  if (await installExists(destination)) {
    await checkBundle(destination, config.nativeArchitecture);
    if (!replace) {
      if (from) throw new Error('SpeakFree is already installed. Pass --replace to install this build.');
      return destination;
    }
  }
  const artifact = from ? undefined : artifacts[config.key];
  if (!from && !artifact) throw noArtifact(config.key);

  await mkdir(config.applications, { recursive: true, mode: 0o755 });
  const staging = await mkdtemp(join(config.applications, '.speakfree-stage-'));
  const stagedApp = join(staging, bundleName);
  const backup = join(staging, 'Previous SpeakFree.app');
  let keepBackup = false;
  try {
    if (from) {
      const source = await realpath(resolve(from));
      if (source === await realpath(config.applications) + '/' + bundleName) {
        throw new Error('Choose a source app outside the installation destination.');
      }
      await checkBundle(source, config.nativeArchitecture);
      tool(tools.archive, [source, stagedApp]);
    } else {
      const downloads = await mkdtemp(join(tmpdir(), 'speakfree-download-'));
      try {
        const archive = join(downloads, 'SpeakFree.zip');
        await downloadArtifact(artifact, archive);
        tool(tools.archive, ['-x', '-k', archive, staging]);
        tool(tools.quarantine, [
          '-w', 'com.apple.quarantine',
          `0081;${Math.floor(Date.now() / 1000).toString(16)};SpeakFree;`, stagedApp,
        ]);
      } finally {
        await rm(downloads, { recursive: true, force: true });
      }
    }
    await checkBundle(stagedApp, config.nativeArchitecture, from ? undefined : version);

    return await withInstallationLock(config.applications, async () => {
      const hasPrevious = await installExists(destination);
      if (hasPrevious) {
        if (!replace) throw new Error('Another invocation installed SpeakFree. Run speakfree to open it.');
        await checkBundle(destination, config.nativeArchitecture);
        await rename(destination, backup);
      }
      try {
        await rename(stagedApp, destination);
      } catch (error) {
        if (hasPrevious) {
          try {
            await rename(backup, destination);
          } catch {
            keepBackup = true;
            throw new Error(`Installation was interrupted. Your previous app is at ${backup}.`);
          }
        }
        throw error;
      }
      return destination;
    });
  } finally {
    if (!keepBackup) await rm(staging, { recursive: true, force: true });
  }
}

export async function uninstallApp(config) {
  const bundle = join(config.applications, bundleName);
  if (!(await installExists(bundle))) return false;
  return withInstallationLock(config.applications, async () => {
    if (!(await installExists(bundle))) return false;
    await identify(bundle);
    await rm(bundle, { recursive: true });
    return true;
  });
}

export function stopRunningApp(bundle) {
  if (process.platform !== 'darwin') return;
  if (bundle) {
    spawnSync(appExecutable(bundle), ['--unregister-login'], { stdio: 'ignore' });
  }
  if (spawnSync('/usr/bin/pgrep', ['-x', 'SpeakFree'], { stdio: 'ignore' }).status !== 0) {
    return;
  }
  spawnSync('/usr/bin/osascript', ['-e', `tell application id "${bundleID}" to quit`], { stdio: 'ignore' });
  const deadline = Date.now() + 3000;
  while (Date.now() < deadline) {
    if (spawnSync('/usr/bin/pgrep', ['-x', 'SpeakFree'], { stdio: 'ignore' }).status !== 0) {
      return;
    }
    Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 100);
  }
  spawnSync('/usr/bin/pkill', ['-x', 'SpeakFree'], { stdio: 'ignore' });
}

export function purgeUserData() {
  if (process.platform !== 'darwin') return;
  spawnSync('/usr/bin/defaults', ['delete', bundleID], { stdio: 'ignore' });
  spawnSync('/usr/bin/security', [
    'delete-generic-password', '-s', 'org.speakfree.app.gemini', '-a', 'api-key',
  ], { stdio: 'ignore' });
}
