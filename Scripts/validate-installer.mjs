// Run the installer JXA with inert AppKit and task adapters. Never register an app.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { runInNewContext } from "node:vm";

const script = readFileSync(new URL("installer/register-installed.js", import.meta.url), "utf8");
const app = "/Applications/MouseEasy.app";
const id = "io.github.yyfan.MouseWorkbench.dev";
const old = "/Volumes/MouseEasy 1.0/MouseEasy.app";
const userCopy = "/Users/test/Applications/MouseEasy.app";
const registrar = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister";
const remove = "-u " + app, add = "-f " + app, index = "-i " + app;

function simulate({ paths = [app], identity = id, executable = true, failures = [], interrupt = false } = {}) {
    const events = [];
    const $ = {
        NSBundle: { bundleWithPath: () => ({ isNil: () => false, bundleIdentifier: identity }) },
        NSFileManager: { defaultManager: { isExecutableFileAtPath: () => executable } },
        NSWorkspace: { sharedWorkspace: { URLsForApplicationsWithBundleIdentifier(key) {
            assert.equal(key, id);
            return { count: paths.length, objectAtIndex: i => ({ path: paths[i] }) };
        } } },
        NSThread: { sleepForTimeInterval(seconds) {
            events.push("wait " + seconds);
            if (interrupt) throw Error("interrupted");
        } },
        NSTask: { alloc: { get init() {
            return { get launch() {
                const [flag, path] = this.arguments;
                assert.equal(this.launchPath, flag === "-i" ? "/usr/bin/mdimport" : registrar);
                events.push(flag + " " + path);
                this.terminationStatus = flag === failures[0] && failures.shift() ? 1 : 0;
            } };
        } } }
    };
    const context = { $, ObjC: { import() {}, unwrap: value => value } };
    const run = () => runInNewContext(script + "\nrun()", context);
    if (interrupt) assert.throws(run, /interrupted/);
    else run();
    return events;
}

assert.deepEqual(simulate({ paths: [] }), [add, index]);
assert.deepEqual(simulate({ paths: [old, app, userCopy] }), ["-u " + old, remove, "wait 2", add, index]);
assert.deepEqual(simulate({ identity: id + ".preview" }), []);
assert.deepEqual(simulate({ executable: false }), []);
assert.deepEqual(simulate({ failures: ["-u"] }), [remove, add, index]);
assert.deepEqual(simulate({ failures: ["-f"] }), [remove, "wait 2", add, "wait 1", add, index]);
assert.throws(() => simulate({ failures: ["-f", "-f"] }), /Could not register/);
assert.deepEqual(simulate({ interrupt: true }), [remove, "wait 2", add]);
console.log("Installer registration checks passed.");
