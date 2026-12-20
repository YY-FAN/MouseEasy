// Invoked as the console user. Only retire copies created by past MouseEasy
// build or installer layouts. Other user installations keep their registration.
ObjC.import("AppKit");
function run() {
    const id = "io.github.yyfan.MouseWorkbench.dev";
    const installed = "/Applications/MouseEasy.app";
    const registrar = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister";
    const bundleID = path => {
        const bundle = $.NSBundle.bundleWithPath(path);
        return !bundle.isNil() && ObjC.unwrap(bundle.bundleIdentifier) === id;
    };
    if (!bundleID(installed) ||
        !$.NSFileManager.defaultManager.isExecutableFileAtPath(installed + "/Contents/MacOS/MouseEasy")) return;
    function invoke(tool, flag, path) {
        const task = $.NSTask.alloc.init;
        task.launchPath = tool;
        task.arguments = [flag, path];
        task.launch;
        task.waitUntilExit;
        return task.terminationStatus === 0;
    }
    const paths = $.NSWorkspace.sharedWorkspace.URLsForApplicationsWithBundleIdentifier(id);
    let registered = false;
    const oldBuild = /\/build\/(?:MouseEasy\.app|candidates\/[^/]+\/MouseEasy\.app|local\/(?:products\.noindex\/MouseEasy\.app|archives\.noindex\/[^/]+\.app\.saved))$/;
    const oldImage = /^\/Volumes\/MouseEasy [\d.]+(?: \d+)?\/MouseEasy\.app$/;
    for (let i = 0; i < paths.count; i++) {
        const path = ObjC.unwrap(paths.objectAtIndex(i).path);
        if (path === installed) registered = true;
        else if ((oldBuild.test(path) || oldImage.test(path)) && bundleID(path))
            invoke(registrar, "-u", path);
    }
    // A forced update alone can leave an existing app searchable but absent
    // from All Apps. Give the launcher time to observe removal before adding it back.
    try {
        if (registered && invoke(registrar, "-u", installed))
            $.NSThread.sleepForTimeInterval(2);
    } finally {
        if (!invoke(registrar, "-f", installed)) {
            $.NSThread.sleepForTimeInterval(1);
            if (!invoke(registrar, "-f", installed)) throw Error("Could not register installed MouseEasy");
        }
    }
    if (!invoke("/usr/bin/mdimport", "-i", installed))
        console.log("MouseEasy: Spotlight import request failed");
}
