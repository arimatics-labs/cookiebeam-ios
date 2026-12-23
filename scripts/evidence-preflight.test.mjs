/**
 * Linux preflight for the Apple evidence run (sdks/ios/scripts/evidence.sh), which needs a paid
 * hosted Mac. On 2026-12-03 thirteen Mac runs each found one problem that plain text already
 * showed: a test asked for an accessibility identifier or a phrase the app never renders, the
 * offline vendor list lacked what a test relies on, a bundled file was not in the project. This
 * reads the Swift sources, the XcodeGen spec and the fixtures and fails on those before a Mac starts
 * (the `parity` job of ios-sdk.yml runs it, and the `swift` job waits for that job). No dependencies:
 * `node --test sdks/ios/scripts/evidence-preflight.test.mjs`.
 *
 * It cannot tell whether a test passes on a simulator: layout, scrolling, timing and the
 * accessibility audit only show there. Swift syntax and types are checked separately by
 * sdks/ios/scripts/typecheck-ui-tests.sh.
 */
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import { fileURLToPath } from 'node:url';

// Paths below are relative to the repository root, wherever the test is started from.
process.chdir(fileURLToPath(new URL('../../..', import.meta.url)));

const ios = 'sdks/ios';
const policyDir = `${ios}/Tests/CookieBeamUITests/Tcf/Policy`;
const sampleDir = `${ios}/Examples/CookieBeamSample`;
const fixtures = 'sdks/contract/fixtures/tcf';

function swiftFiles(dir) {
  return readdirSync(dir, { withFileTypes: true }).flatMap(entry =>
    entry.isDirectory() ? swiftFiles(join(dir, entry.name)) : entry.name.endsWith('.swift') ? [join(dir, entry.name)] : []);
}
const read = path => readFileSync(path, 'utf8');
/** Code only: a `//` comment may quote identifiers that the code no longer uses. */
const code = text => text.split('\n').map(line => line.replace(/^\s*\/\/.*$/, '')).join('\n');

const policyTests = swiftFiles(policyDir).map(path => ({ path, text: code(read(path)) }));
const uiSources = [...swiftFiles(`${ios}/Sources/CookieBeamUI`), ...swiftFiles(`${sampleDir}/Sources`)]
  .map(path => ({ path, text: code(read(path)) }));
const spec = read(`${sampleDir}/project.yml`);

/** A Swift string literal that starts with `prefix`, and whether more is appended to it (`"a-" + b`). */
function literals(text, prefix) {
  const pattern = new RegExp(`"(${prefix}(?:[^"\\\\]|\\\\\\([^)]*\\)|\\\\.)*)"(\\s*\\+)?`, 'g');
  return [...text.matchAll(pattern)].map(match => ({ value: match[1], open: Boolean(match[2]) }));
}
const escape = text => text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
/**
 * A literal with `\(…)` interpolations as a regular expression over rendered identifiers. GVL ids
 * (`vendor.id`, `purpose.id`, …) render as numbers, everything else (`title`, `detail.id`) as a word,
 * so "tcf-vendor-legint-11" does not pass for "tcf-vendor-\(vendor.id)-\(detail.id)".
 */
function rendered(literal) {
  let body = '';
  let rest = literal.value;
  for (let match; (match = rest.match(/\\\(([^)]*)\)/)); rest = rest.slice(match.index + match[0].length)) {
    body += escape(rest.slice(0, match.index)) + (/(?:vendor|purpose|provider|item|text)\.id$/.test(match[1]) ? '[0-9]+' : '[A-Za-z]+');
  }
  return new RegExp(`^${body}${escape(rest)}${literal.open ? '.*' : ''}$`);
}

describe('Apple evidence preflight (Linux)', () => {
  it('finds the policy tests and the UI sources', () => {
    assert.ok(policyTests.length >= 30, 'policy tests found');
    assert.ok(uiSources.length >= 10, 'UI sources found');
  });

  it('every accessibility identifier a policy test asks for is rendered by the SDK or the sample', () => {
    const renderedIds = uiSources.flatMap(source => literals(source.text, 'tcf-')).map(rendered);
    const plainIds = new Set(uiSources.flatMap(source => [...source.text.matchAll(/accessibilityIdentifier\("([^"\\]+)"\)/g)].map(m => m[1])));
    const missing = [];
    for (const test of policyTests) {
      for (const literal of literals(test.text, 'tcf-')) {
        // An identifier built in the test (`"tcf-vendor-1-" + id`, `"tcf-x-\(liVendor)"`) is checked
        // with a sample value in each gap.
        const sample = literal.value.replace(/\\\([^)]*\)/g, '7') + (literal.open ? 'x' : '');
        if (!renderedIds.some(pattern => pattern.test(sample))) missing.push(`${test.path}: "${literal.value}"`);
      }
      // Identifiers without the tcf- prefix, read through an element query: app.buttons["privacy-choices"].
      for (const match of test.text.matchAll(/\b(?:buttons|staticTexts|otherElements|switches)\["([^"\\]+)"\]/g)) {
        if (!match[1].startsWith('tcf-') && !plainIds.has(match[1])) missing.push(`${test.path}: "${match[1]}"`);
      }
    }
    assert.deepEqual(missing, [], 'identifiers no SwiftUI source renders');
  });

  it('every form screenshot is captured exactly once, by the test class the exporter expects', () => {
    // export-evidence.py: NW-P01..32 without 24, plus NW-P14-de; "NW-Pnn" must come from a test whose
    // identifier contains "NwPnn"; a second image with the same name fails the export.
    const captures = policyTests.flatMap(test => [...test.text.matchAll(/capture\("(NW-P\d{2}(?:-[a-z]+)*)"(?:,\s*suffix:\s*"([^"]*)")?\)/g)]
      .map(match => ({ name: match[1] + (match[2] ?? ''), path: test.path, text: test.text })));
    const names = captures.map(capture => capture.name);
    assert.deepEqual(names.filter((name, index) => names.indexOf(name) !== index), [], 'duplicate screenshot names');
    const required = [...Array.from({ length: 32 }, (_, index) => index + 1).filter(n => n !== 24)
      .map(n => `NW-P${String(n).padStart(2, '0')}`), 'NW-P14-de'];
    assert.deepEqual(required.filter(name => !names.includes(name)), [], 'form screenshots no test captures');
    for (const capture of captures) {
      const number = capture.name.match(/^NW-P(\d{2})/)[1];
      assert.match(capture.text, new RegExp(`class NwP${number}\\w*: TcfPolicyTest`), `${capture.name} is captured in ${capture.path}`);
    }
  });

  it('every file the sample loads from its bundle is in the project and in the repository', () => {
    const sampleSources = swiftFiles(`${sampleDir}/Sources`).map(read).join('\n');
    const names = new Set([...sampleSources.matchAll(/\bresource\("([^"\\]+)"\)/g)].map(match => match[1]));
    assert.ok(names.size >= 4, 'bundled resource names found');
    for (const name of names) {
      const entry = spec.match(new RegExp(`- path: (\\S*/${escape(name)}\\.json)\\n\\s+buildPhase: resources`));
      assert.ok(entry, `${name}.json is a bundled resource in project.yml`);
      assert.ok(existsSync(join(sampleDir, entry[1])), `${entry[1]} exists`);
    }
    // Two bundled files with one file name would overwrite each other in the app bundle.
    const bundled = [...spec.matchAll(/- path: (\S+\.json)\n\s+buildPhase: resources/g)].map(match => match[1].split('/').pop());
    const perTarget = bundled.filter(name => name !== 'cases.json');
    assert.equal(new Set(perTarget).size, perTarget.length, `bundled file names are unique: ${perTarget.join(', ')}`);
  });

  describe('offline submission data has what the policy tests rely on', () => {
    const fixture = read(`${sampleDir}/Sources/ParityFixture.swift`);
    const vendors = fixture.match(/static let submissionVendors = \[([0-9, ]+)\]/)[1].split(',').map(id => Number(id.trim()));
    const base = read(`${policyDir}/TcfPolicyTest.swift`);
    const liVendor = Number(base.match(/var liVendor: Int \{ (\d+) \}/)[1]);
    const gvl = name => JSON.parse(read(`${fixtures}/gvl/${name}.json`));
    const english = gvl('full-snapshot');
    const german = gvl('full-snapshot-de');
    const selected = vendors.map(id => english.vendors[String(id)]);

    it('uses the same vendors as the Android evidence, all of them in both snapshots', () => {
      const android = read('sdks/android/consent-android/src/test/kotlin/com/cookiebeam/consent/android/tcf/policy/TcfPolicyFixture.kt');
      const androidData = read('sdks/android/consent-android/src/test/kotlin/com/cookiebeam/consent/android/tcf/EvidenceData.kt');
      const androidVendors = androidData.match(/OFFLINE_VENDORS = listOf\(([0-9, ]+)\)/)[1].split(',').map(id => Number(id.trim()));
      assert.deepEqual(vendors, androidVendors);
      assert.equal(Number(android.match(/LI_VENDOR = if \(SUBMISSION\) (\d+) else/)[1]), liVendor);
      for (const id of vendors) {
        assert.ok(english.vendors[String(id)], `vendor ${id} in full-snapshot.json`);
        assert.ok(german.vendors[String(id)], `vendor ${id} in full-snapshot-de.json`);
      }
      assert.equal(english.vendorListVersion, german.vendorListVersion);
      // The sample tells the SDK which list version to expect; a different one keeps the layer closed.
      assert.ok(fixture.includes(`gvl["vendorListVersion"] = ${english.vendorListVersion}`), 'the sample announces the snapshot version');
    });

    it('vendor 1 shows consent purposes, a privacy link, retention and data categories (NW-P19, 27, 28)', () => {
      const vendor = english.vendors['1'];
      assert.ok(vendors.includes(1));
      assert.ok(vendor.purposes.includes(1));
      assert.ok(vendor.urls.some(url => url.privacy));
      assert.ok(vendor.dataRetention);
      assert.ok(vendor.dataDeclaration.length > 0);
    });

    it('the LI vendor declares legitimate interest and an explanation link (NW-P18, 26)', () => {
      const vendor = english.vendors[String(liVendor)];
      assert.ok(vendors.includes(liVendor));
      assert.ok(vendor.legIntPurposes.length > 0);
      assert.ok(vendor.urls.some(url => url.legIntClaim));
    });

    it('purposes 1 and 2 and special feature 1 have the vendors the tests toggle and count (NW-P20, 21, 23, 25)', () => {
      assert.ok(selected.some(vendor => vendor.purposes.includes(1)), 'consent toggle for purpose 1');
      assert.ok(selected.some(vendor => vendor.purposes.includes(2)), 'consent count for purpose 2');
      assert.ok(selected.some(vendor => vendor.legIntPurposes.includes(2)), 'objection and LI count for purpose 2');
      assert.ok(selected.some(vendor => vendor.specialFeatures.includes(1)), 'opt-in for special feature 1');
    });

    it('the official purpose names the tests compare are the snapshots’ own (NW-P14)', () => {
      const asserted = file => read(`${policyDir}/${file}`).match(/visible\("tcf-purpose-name-1"\)\.label, "([^"]+)"/)[1];
      assert.equal(asserted('NwP14OfficialNamesTests.swift'), english.purposes['1'].name);
      assert.equal(asserted('NwP14GermanTests.swift'), german.purposes['1'].name);
    });
  });

  it('every phrase a policy test requires is in the shipped English text of that element', () => {
    // requireText("tcf-x", contains: "phrase"): the element's text comes from TcfCopy.fallback (the
    // offline evidence publishes no copy overrides), found through the key on the line that sets
    // the identifier. Run 47186612551 failed on "this app only" against "Your choices apply to this app."
    const copySource = read(`${ios}/Sources/CookieBeamUI/Tcf/TcfCopy.swift`);
    const fallback = new Map([...copySource.slice(copySource.indexOf('static let fallback')).matchAll(/"([A-Za-z0-9.]+)":\s*"((?:[^"\\]|\\.)*)"/g)]
      .map(match => [match[1], match[2]]));
    const keysOf = id => uiSources.flatMap(source => source.text.split('\n'))
      .filter(line => line.includes(`accessibilityIdentifier("${id}")`))
      .flatMap(line => [...line.matchAll(/\b(?:text|counted)\("([A-Za-z0-9.]+)"/g)].map(match => match[1]));
    // Elements whose text is assembled away from the line that names them: identifier -> copy keys.
    const assembled = {
      'tcf-storage-data': ['storageAndDataText'],
      'tcf-vendor-count': ['vendorCountText'],
      'tcf-withdrawal': ['tcf.native.withdrawalLocation', 'tcf.native.privacyChoicesLocation'],
      'tcf-li-notice': ['legitimateInterestNotice'],
      'tcf-storage-disclosure': ['tcf.native.storageDisclosure'],
    };
    // Values the SDK fills into placeholders at run time.
    const filled = text => text.replace('{keys}', 'IABTCF_TCString').replace('{location}', fallback.get('tcf.native.privacyChoicesLocation') ?? '');
    const problems = [];
    for (const test of policyTests) {
      for (const match of test.text.matchAll(/requireText\("([^"]+)", contains: "([^"]+)"\)/g)) {
        const [, id, phrase] = match;
        const keys = keysOf(id).length ? keysOf(id) : assembled[id] ?? [];
        if (!keys.length) { problems.push(`${test.path}: no copy key known for ${id}; add it to "assembled"`); continue; }
        const text = keys.map(key => filled(fallback.get(key) ?? '')).join(' ');
        if (!text.toLowerCase().includes(phrase.toLowerCase())) problems.push(`${test.path}: ${id} reads "${text}", which lacks "${phrase}"`);
      }
    }
    assert.deepEqual(problems, []);
    for (const [id, keys] of Object.entries(assembled)) {
      for (const key of keys) assert.ok(fallback.has(key), `${id}: copy key ${key} exists`);
    }
  });

  it('the evidence script keeps going, keeps its logs and signs the sample so its Keychain works', () => {
    const script = read(`${ios}/scripts/evidence.sh`);
    // Unsigned simulator apps cannot read the Keychain: the journal is unreadable and no layer opens.
    const policyCommands = script.split('\n').filter(line => line.includes('CookieBeamSample.xcodeproj')).join('\n');
    assert.ok(!policyCommands.includes('CODE_SIGNING_ALLOWED=NO'), 'the sample app is signed');
    assert.ok(script.includes('SAMPLE_SIGNING=(CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=)'));
    assert.ok(script.includes('report-results.py'));
    assert.ok(script.includes('-test-timeouts-enabled YES'));
    const workflow = read('.github/workflows/ios-sdk.yml');
    const upload = workflow.slice(workflow.indexOf('Upload evidence run diagnostics'));
    assert.match(upload, /^\s+if: always\(\)/m, 'the diagnostics upload runs after a failed run too');
    assert.match(workflow, /\n  swift:\n    needs: \[parity, linux\]\n/, 'the Mac job waits for the Linux jobs');
  });
});
