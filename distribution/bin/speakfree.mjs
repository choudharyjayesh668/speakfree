#!/usr/bin/env node
import { spawnSync } from 'node:child_process';
import { existsSync, readFileSync, readdirSync, rmSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import {
  appExecutable, bundleName, findInstalledApp, installApp, installationConfig,
  purgeUserData, stopRunningApp, uninstallApp,
} from '../installer.mjs';

const metadata = JSON.parse(readFileSync(new URL('../package.json', import.meta.url), 'utf8'));
const artifacts = JSON.parse(readFileSync(new URL('../artifacts.json', import.meta.url), 'utf8'));
const help = `SpeakFree · Voice dictation with Google Gemini

  speakfree                                   Open SpeakFree
  speakfree --version                         Print the CLI version
  speakfree --help                            Show this help
  speakfree install [--from PATH] [--replace] Install into ~/Applications
  speakfree status                            Show installation and running status
  speakfree doctor                            Inspect the native installation
  speakfree uninstall [--purge]               Stop and remove SpeakFree.app

The first launch can install a release when one is included in this CLI's catalog.
Dictation requires an Internet connection and your Gemini API key.
`;

function run(command, args) {
  const result = spawnSync(command, args, { stdio: 'inherit' });
  if (result.error) throw result.error;
  if (result.signal) throw new Error(`The process ended with ${result.signal}.`);
  return result.status ?? 1;
}

function installOptions(args) {
  const options = {};
  for (let index = 0; index < args.length; index += 1) {
    const arg = args[index];
    if (arg === '--from' && !options.from && args[index + 1] && !args[index + 1].startsWith('--')) {
      options.from = args[++index];
    } else if (arg === '--replace' && !options.replace) {
      options.replace = true;
    } else {
      throw new Error('Usage: speakfree install [--from PATH] [--replace]');
    }
  }
  return options;
}

function removeLaunchAgents() {
  const agentsDir = join(homedir(), 'Library', 'LaunchAgents');
  if (!existsSync(agentsDir)) return;
  const uid = typeof process.getuid === 'function' ? process.getuid() : '';
  for (const name of readdirSync(agentsDir)) {
    if (name === 'org.speakfree.app.plist' || (name.startsWith('local.speakfree.') && name.endsWith('.plist'))) {
      const label = name.slice(0, -'.plist'.length);
      if (uid !== '') {
        spawnSync('/bin/launchctl', ['bootout', `gui/${uid}/${label}`], { stdio: 'ignore' });
      }
      rmSync(join(agentsDir, name), { force: true });
    }
  }
}

async function main([command, ...args]) {
  if ((command === '--help' || command === '-h') && args.length === 0) {
    process.stdout.write(help);
    return 0;
  }
  if ((command === '--version' || command === '-v') && args.length === 0) {
    console.log(metadata.version);
    return 0;
  }

  const config = installationConfig();
  if (command === undefined || command === 'install') {
    const options = installOptions(args);
    if (options.replace) {
      const existing = await findInstalledApp(config).catch(() => undefined);
      stopRunningApp(existing);
    }
    const bundle = await installApp({
      config, artifacts, version: metadata.version, ...options,
    });
    if (command === 'install') {
      console.log(`SpeakFree is installed at ${bundle}`);
      console.log('Run speakfree to open the app, add your Gemini API key, and complete permission setup.');
      return 0;
    }
    return run('/usr/bin/open', [bundle]);
  }
  if (command === 'uninstall') {
    const purge = args.length === 1 && args[0] === '--purge';
    if (args.length > 0 && !purge) {
      throw new Error('Usage: speakfree uninstall [--purge]');
    }
    const existing = await findInstalledApp(config).catch(() => undefined);
    stopRunningApp(existing);
    removeLaunchAgents();
    const removed = await uninstallApp(config);
    const systemCopy = join('/Applications', bundleName);
    if (existsSync(systemCopy)) {
      try { rmSync(systemCopy, { recursive: true, force: true }); } catch {}
    }
    const supportDir = join(homedir(), 'Library', 'Application Support', 'SpeakFree');
    rmSync(join(supportDir, 'instance.lock'), { force: true });
    if (purge) {
      purgeUserData();
      rmSync(join(supportDir, 'history.json'), { force: true });
      console.log('Removed SpeakFree.app, settings, history, and Gemini Keychain credentials.');
    } else {
      console.log(removed
        ? 'Removed SpeakFree.app. Settings, Keychain credentials, and local data are retained.'
        : 'SpeakFree.app is already absent from ~/Applications.');
    }
    console.log('To remove the CLI command, run: npm uninstall -g speakfree  or  bun remove -g speakfree');
    return 0;
  }
  if (command === 'status' && args.length === 0) {
    const bundle = await findInstalledApp(config);
    const running = spawnSync('/usr/bin/pgrep', ['-x', 'SpeakFree'], { stdio: 'ignore' }).status === 0;
    console.log(`App:     ${bundle ?? 'not installed'}`);
    console.log(`Running: ${running ? 'yes' : 'no'}`);
    if (bundle) return run(appExecutable(bundle), ['--doctor']);
    return 1;
  }
  if (command !== 'doctor' || args.length !== 0) {
    throw new Error('Unknown command. Run speakfree --help.');
  }
  const bundle = await findInstalledApp(config);
  if (!bundle) throw new Error('SpeakFree is not installed. Run speakfree install.');
  return run(appExecutable(bundle), ['--doctor']);
}

try {
  process.exitCode = await main(process.argv.slice(2));
} catch (error) {
  console.error(`SpeakFree: ${error.message}`);
  process.exitCode = 1;
}
