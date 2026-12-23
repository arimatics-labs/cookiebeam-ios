#!/usr/bin/env node
// Linux-runnable parity check between the iOS SDK (sdks/ios) and the Android core
// (sdks/android/consent-core). Swift is not available on the Linux CI runners, so this
// catches drift that `swift test` would only catch on macOS:
//
//   1. Contract constants: Consent Mode keys (order, wire and Firebase names), banner reasons
//      and whether each shows the banner, consent methods, platforms, storage key layout,
//      SDK version, schema versions and the default base URL; plus the server's
//      CONSENT_MODE_V2_KEYS and CONSENT_LOG_PLATFORMS in lib/mobile/config-contract.ts.
//   2. Fixtures: both SDKs read the shared files in sdks/contract/fixtures (one copy); they
//      must exist and the Swift tests must load them.
//   3. Tests one-for-one: every Kotlin @Test (and @TestFactory) has a Swift test marked
//      `// android: <name>`, and every Swift test is marked `// android:` or `// ios-only:`.
//
// Usage: node sdks/ios/scripts/check-parity.mjs   (exit 1 and a list of problems on drift)

import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '../../..');
const KT = 'sdks/android/consent-core/src/main/kotlin/com/cookiebeam/consent';
const KT_TEST = 'sdks/android/consent-core/src/test/kotlin/com/cookiebeam/consent';
const SHARED_FIXTURES = 'sdks/contract/fixtures';
const SW = 'sdks/ios/Sources/CookieBeam';
const SW_TEST = 'sdks/ios/Tests/CookieBeamTests';

const read = (path) => readFileSync(join(ROOT, path), 'utf8');
const problems = [];
const expectEqual = (label, kotlin, swift) => {
  const a = JSON.stringify(kotlin);
  const b = JSON.stringify(swift);
  if (a !== b) problems.push(`${label}: reference ${a} != iOS ${b}`);
};
const all = (text, regex) => [...text.matchAll(regex)];
/**
 * The body of `enum class <name>` / `enum <name>` up to its closing brace at column 0 (or
 * `terminator`, e.g. `\n)` for a Kotlin data class's constructor).
 */
const block = (text, header, terminator = '\n}') => {
  const start = text.indexOf(header);
  if (start < 0) {
    problems.push(`missing declaration: ${header}`);
    return '';
  }
  const end = text.indexOf(terminator, start);
  return text.slice(start, end < 0 ? undefined : end);
};
const snakeToCamel = (s) => s.toLowerCase().replace(/_([a-z])/g, (_, c) => c.toUpperCase());

// 1. Contract constants ------------------------------------------------------------------

const ktMode = read(`${KT}/ConsentMode.kt`);
const swMode = read(`${SW}/ConsentMode.swift`);
const ktKeys = all(block(ktMode, 'enum class ConsentModeKey'), /^\s+([A-Z_]+)\("([a-z_]+)", (?:"([A-Z_]+)"|null)\)/gm).map(
  (m) => ({ wire: m[2], firebase: m[3] ?? null }),
);
const swKeyBlock = block(swMode, 'public enum ConsentModeKey');
const swCases = all(swKeyBlock, /^\s+case (\w+) = "([a-z_]+)"/gm).map((m) => ({ name: m[1], wire: m[2] }));
const swFirebase = Object.fromEntries(
  all(swKeyBlock, /case \.(\w+): return (nil|"([A-Z_]+)")/g).map((m) => [m[1], m[3] ?? null]),
);
expectEqual(
  'ConsentModeKey (order, wire name, Firebase name)',
  ktKeys,
  swCases.map((c) => ({ wire: c.wire, firebase: c.name in swFirebase ? swFirebase[c.name] : 'MISSING' })),
);
const contract = read('lib/mobile/config-contract.ts');
const serverKeys = all(contract.match(/CONSENT_MODE_V2_KEYS = \[([^\]]*)\]/)?.[1] ?? '', /'([a-z_]+)'/g).map((m) => m[1]);
expectEqual('server CONSENT_MODE_V2_KEYS vs iOS ConsentModeKey', serverKeys, swCases.map((c) => c.wire));
const serverPlatforms = all(contract.match(/CONSENT_LOG_PLATFORMS = \[([^\]]*)\]/)?.[1] ?? '', /'([a-z-]+)'/g).map((m) => m[1]);

const ktState = read(`${KT}/ConsentState.kt`);
const swState = read(`${SW}/ConsentState.swift`);
const ktReasons = all(block(ktState, 'enum class BannerReason'), /^\s+([A-Z_]+)\((true|false)\)/gm).map((m) => ({
  name: m[1],
  needsBanner: m[2] === 'true',
}));
const swReasonBlock = block(swState, 'public enum BannerReason');
const swReasonNames = all(swReasonBlock, /^\s+case (\w+) = "([A-Z_]+)"/gm).map((m) => ({ swift: m[1], name: m[2] }));
const swNoBanner = new Set(
  (swReasonBlock.match(/case ([.\w, ]+): return false/)?.[1] ?? '').split(',').map((s) => s.trim().slice(1)),
);
expectEqual(
  'BannerReason (order, name, needsBanner)',
  ktReasons,
  swReasonNames.map((r) => ({ name: r.name, needsBanner: !swNoBanner.has(r.swift) })),
);
for (const r of swReasonNames) {
  if (snakeToCamel(r.name) !== r.swift) problems.push(`BannerReason case ${r.swift} should be ${snakeToCamel(r.name)}`);
}

const ktMethods = all(block(ktState, 'enum class ConsentMethod'), /^\s+([A-Z_]+),?$/gm).map((m) => m[1]);
const swMethods = all(block(swState, 'public enum ConsentMethod'), /case \w+ = "([A-Z_]+)"/g).map((m) => m[1]);
expectEqual('ConsentMethod persisted names', ktMethods, swMethods);
expectEqual(
  'ConsentState storage schema',
  ktState.match(/STORAGE_SCHEMA: Int = (\d+)/)?.[1],
  swState.match(/storageSchema = (\d+)/)?.[1],
);
const ktStateFields = all(block(ktState, 'public data class ConsentState('), /^\s+val (\w+):/gm).map((m) => m[1]);
const swStateFields = swState.match(/private enum CodingKeys: String, CodingKey \{\s*case ([^}]+?)\s*\}/)?.[1]
  ?.split(',')
  .map((s) => s.trim());
expectEqual('ConsentState persisted fields', ktStateFields, swStateFields);
if (!/\.sortedKeys/.test(swState)) problems.push('ConsentState.toJson must use sorted keys');

const ktConsent = read(`${KT}/CookieBeamConsent.kt`);
const swConsent = read(`${SW}/CookieBeamConsent.swift`);
const ktPlatforms = all(block(ktConsent, 'enum class Platform'), /[A-Z_]+\("([a-z-]+)"\)/g).map((m) => m[1]);
const swPlatforms = all(block(swConsent, 'public enum Platform'), /case \w+ = "([a-z-]+)"/g).map((m) => m[1]);
expectEqual('Platform wire names', ktPlatforms, swPlatforms);
expectEqual('server CONSENT_LOG_PLATFORMS (sorted) vs iOS Platform', [...serverPlatforms].sort(), [...swPlatforms].sort());
expectEqual(
  'SDK version',
  ktConsent.match(/VERSION: String = "([^"]+)"/)?.[1],
  swConsent.match(/static let version = "([^"]+)"/)?.[1],
);
if (!/platform: Platform = \.ios/.test(swConsent)) problems.push('iOS CookieBeamOptions must default to platform .ios');

const ktStorage = read(`${KT}/ConsentStorage.kt`);
const swStorage = read(`${SW}/ConsentStorage.swift`);
expectEqual(
  'storage key prefix',
  ktStorage.match(/prefix = "([^"]+)"/)?.[1].replace('$publicBannerId', '{id}').replace('$environment', '{env}'),
  swStorage
    .match(/prefix = "([^"]+)"/)?.[1]
    .replace('\\(publicBannerId)', '{id}')
    .replace('\\(environment)', '{env}'),
);
expectEqual(
  'storage key suffixes',
  all(ktStorage, /val (\w+) = prefix \+ "([^"]+)"/g).map((m) => [m[1], m[2]]),
  all(swStorage, /(\w+) = prefix \+ "([^"]+)"/g).map((m) => [m[1], m[2]]),
);

const ktConfig = read(`${KT}/MobileConfig.kt`);
const swConfig = read(`${SW}/MobileConfig.swift`);
expectEqual(
  'supported config schemaVersion',
  ktConfig.match(/SUPPORTED_SCHEMA_VERSION: Int = (\d+)/)?.[1],
  swConfig.match(/supportedSchemaVersion = (\d+)/)?.[1],
);
const ktApi = read(`${KT}/ConsentApi.kt`);
const swApi = read(`${SW}/ConsentApi.swift`);
expectEqual(
  'default base URL',
  ktApi.match(/DEFAULT_BASE_URL: String = "([^"]+)"/)?.[1],
  swApi.match(/defaultBaseUrl = "([^"]+)"/)?.[1],
);
for (const path of ['/api/v1/mobile/config?', '/api/v1/consent/log']) {
  if (!ktApi.includes(path) || !swApi.includes(path)) problems.push(`endpoint path ${path} missing on one side`);
}
expectEqual(
  'ConsentLogRequest fields',
  all(block(ktApi, 'public data class ConsentLogRequest(', '\n)'), /^\s+val (\w+):/gm).map((m) => m[1]),
  all(block(swApi, 'public struct ConsentLogRequest'), /^\s+public let (\w+):/gm).map((m) => m[1]),
);

// 2. Fixtures ---------------------------------------------------------------------------

const swFixtures = read(`${SW_TEST}/Fixtures.swift`);
const swTestSources = readdirSync(join(ROOT, SW_TEST))
  .filter((f) => f.endsWith('.swift'))
  .map((f) => read(`${SW_TEST}/${f}`))
  .join('\n');
const FIXTURES = [
  'mobile-config-v1-de.json',
  'mobile-config-v1-us-ca.json',
  'mobile-config-v1-fr-platform.json',
  'conformance/decisions.json',
  'conformance/actions.json',
  'consent-log/request-reject-all.json',
  'consent-log/request-custom-with-receipt.json',
  'consent-log/response-201-receipt-issued.json',
  'consent-log/response-201-receipt-unavailable.json',
  'consent-log/response-200-not-stored.json',
];
for (const name of FIXTURES) {
  if (!existsSync(join(ROOT, SHARED_FIXTURES, name))) problems.push(`fixture ${name} is missing from ${SHARED_FIXTURES}`);
  const file = name.split('/').pop();
  if (!swTestSources.includes(file)) problems.push(`no Swift test loads ${name}`);
}
if (!swFixtures.includes('"contract/fixtures"')) problems.push('Fixtures.swift no longer reads sdks/contract/fixtures');

// T018 identity parity: internal SDK constants mirror the compiled web identity.
const webIdentity = read('lib/tcf-identity/cmp-identity.ts');
const kotlinIdentity = read(`${KT}/tcf/CmpIdentity.kt`);
const swiftIdentity = read(`${SW}/Tcf/CmpIdentity.swift`);
// IAB lists CMP 526 for "Native App (Mobile)" since 2026-12-17 (#6316): native and web share the ID.
for (const name of ['COOKIEBEAM_CMP_ID', 'COOKIEBEAM_CMP_VERSION', 'VALIDATION_CMP_ID']) {
  const value = (source) => source.match(new RegExp(name + '[^=\\n]*=\\s*(null|nil|[0-9]+)'))?.[1]?.replace('nil', 'null');
  expectEqual(`${name} Kotlin`, value(webIdentity), value(kotlinIdentity));
  expectEqual(`${name} Swift`, value(webIdentity), value(swiftIdentity));
}
const allowlist = (source, language) => {
  const declaration = source.split('VALIDATION_BANNER_IDS')[1]?.split('\n')[0] ?? '';
  return [...declaration.matchAll(/['"]([^'"]+)['"]/g)].map(m => m[1]).sort();
};
// Native allow-lists exactly the web's validation banners (IAB non-web evidence, #4561), so Kotlin,
// Swift and the web agree.
expectEqual('validation banners Kotlin', allowlist(webIdentity).join(','), allowlist(kotlinIdentity).join(','));
expectEqual('validation banners Swift', allowlist(webIdentity).join(','), allowlist(swiftIdentity).join(','));
function scanSources(directory) {
  if (!existsSync(join(ROOT, directory))) return [];
  return readdirSync(join(ROOT, directory), { withFileTypes: true }).flatMap(entry => entry.isDirectory()
    ? scanSources(`${directory}/${entry.name}`) : [`${directory}/${entry.name}`]);
}
for (const file of [...scanSources('sdks/react-native/src'), ...scanSources('sdks/flutter/lib')]) {
  // The test-only identity name is banned in every source file by tests/unit/tcf-identity/source-guards.test.ts,
  // which also forbids that name in this script, so it is not repeated here.
  if (/\b(?:COOKIEBEAM_CMP_ID|VALIDATION_CMP_ID)\b|\b409[45]\b/.test(read(file))) problems.push(`Wrapper defines CMP identity: ${file}`);
}

// 3. Tests one-for-one ------------------------------------------------------------------

const TEST_PAIRS = [
  ['tcf/BundledConfigTest.kt', 'Tcf/BundledConfigTests.swift'],
  ['tcf/TcfBindingTest.kt', 'Tcf/TcfBindingTests.swift'],
  ['tcf/GvlDiskCacheTest.kt', 'Tcf/GvlDiskCacheTests.swift'],
  ['tcf/TcfLifecycleCorpusTest.kt', 'Tcf/TcfLifecycleCorpusTests.swift'],
  ['tcf/TcfLifecycleTest.kt', 'Tcf/TcfLifecycleTests.swift'],
  ['tcf/TcfApiTest.kt', 'Tcf/TcfApiTests.swift'],
  ['tcf/TcfHygieneTest.kt', 'Tcf/TcfHygieneTests.swift'],
  ['tcf/TcfSessionTest.kt', 'Tcf/TcfSessionTests.swift'],
  ['tcf/TcfDerivedCategoriesTest.kt', 'Tcf/TcfDerivedCategoriesTests.swift'],
  ['tcf/GvlRepositoryTest.kt', 'Tcf/GvlRepositoryTests.swift'],
  ['tcf/TcfLogTest.kt', 'Tcf/TcfLogTests.swift'],
  ['tcf/LayerModelsTest.kt', 'Tcf/LayerModelsTests.swift'],
  ['tcf/TcfConfigParsingTest.kt', 'Tcf/TcfConfigParsingTests.swift'],
  ['tcf/CmpIdentityTest.kt', 'Tcf/CmpIdentityTests.swift'],
  ['tcf/TcfDeciderTest.kt', 'Tcf/TcfDeciderTests.swift'],
  ['tcf/KeyDiffTest.kt', 'Tcf/KeyDiffTests.swift'],
  ['tcf/TcfAdditionalConsentSnapshotTest.kt', 'Tcf/TcfAdditionalConsentSnapshotTests.swift'],
  ['tcf/TcfDisplayLanguageTest.kt', 'Tcf/TcfDisplayLanguageTests.swift'],
  ['tcf/TcfDurabilityTest.kt', 'Tcf/TcfDurabilityTests.swift'],
  ['tcf/TcfPresentationTest.kt', 'Tcf/TcfPresentationTests.swift'],
  ['ConsentDeciderTest.kt', 'ConsentDeciderTests.swift'],
  ['ConsentModeMapperTest.kt', 'ConsentModeMapperTests.swift'],
  ['ConformanceTest.kt', 'ConformanceTests.swift'],
  ['ConsentSyncTest.kt', 'ConsentSyncTests.swift'],
  ['ConsentIdentityTest.kt', 'ConsentIdentityTests.swift'],
  ['ConsentUiTest.kt', 'ConsentUiTests.swift'],
  ['CookieBeamConsentTest.kt', 'CookieBeamConsentTests.swift'],
  ['HttpConsentApiTest.kt', 'HttpConsentApiTests.swift'],
  ['MobileConfigParsingTest.kt', 'MobileConfigParsingTests.swift'],
  ['PendingLogQueueTest.kt', 'PendingLogQueueTests.swift'],
  ['tcf/TcfReviewFixesTest.kt', 'Tcf/TcfReviewFixesTests.swift'],
];
let kotlinTests = 0;
let mirrored = 0;
let iosOnly = 0;
for (const [kt, sw] of TEST_PAIRS) {
  const ktText = read(`${KT_TEST}/${kt}`);
  const ktNames = [
    ...all(ktText, /@Test\s+fun `([^`]+)`/g).map((m) => m[1]),
    ...all(ktText, /@Test\s+fun (\w+)\(/g).map((m) => m[1]),
    ...all(ktText, /@TestFactory\s+fun (\w+)\(/g).map((m) => m[1]),
  ];
  const swText = read(`${SW_TEST}/${sw}`);
  const lines = swText.split('\n');
  const marked = [];
  lines.forEach((line, i) => {
    if (!/^\s+func test\w*\(/.test(line)) return;
    const previous = lines[i - 1]?.trim() ?? '';
    const android = previous.match(/^\/\/ android: (.+)$/);
    if (android) marked.push(android[1]);
    else if (/^\/\/ ios-only: /.test(previous)) iosOnly++;
    else problems.push(`${sw}:${i + 1}: test needs a "// android: <name>" or "// ios-only: <why>" comment above it`);
  });
  kotlinTests += ktNames.length;
  for (const name of ktNames) {
    if (marked.includes(name)) mirrored++;
    else problems.push(`${sw}: no iOS test for Android "${name}" (${kt})`);
  }
  for (const name of marked) {
    if (!ktNames.includes(name)) problems.push(`${sw}: "// android: ${name}" matches no test in ${kt}`);
  }
  if (new Set(marked).size !== marked.length) problems.push(`${sw}: an Android test is mirrored twice`);
}
// Encoder tests are Android-only: the Apple implementation is the web bundle, whose
// corpus gate runs under Node and real JSC, plus the Swift bridge test on macOS.
const androidOnly = new Set(['tcf/codec/TcStringCodecTest.kt', 'tcf/TcSemanticsTest.kt', 'tcf/TcfConformanceTest.kt', 'tcf/DecodeCasesTest.kt']);
const extraKotlin = scanSources(KT_TEST).map(path => path.slice(KT_TEST.length + 1)).filter(
  f => f.endsWith('Test.kt') && !TEST_PAIRS.some(([kt]) => kt === f) && !androidOnly.has(f),
);
for (const f of extraKotlin) problems.push(`Android test class ${f} has no iOS counterpart in TEST_PAIRS`);

// Report --------------------------------------------------------------------------------

if (problems.length > 0) {
  console.error(`iOS/Android SDK parity: ${problems.length} problem(s)`);
  for (const p of problems) console.error(`  - ${p}`);
  process.exit(1);
}
console.log(
  `iOS/Android SDK parity OK: ${ktKeys.length} Consent Mode keys, ${ktReasons.length} banner reasons, ` +
    `${ktPlatforms.length} platforms, ${mirrored}/${kotlinTests} Android tests mirrored (+${iosOnly} iOS-only).`,
);
