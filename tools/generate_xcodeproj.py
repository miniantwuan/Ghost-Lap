#!/usr/bin/env python3
"""Regenerates GhostLane.xcodeproj/project.pbxproj (and the shared scheme) from the files on disk.

Run from the repository root:  python3 tools/generate_xcodeproj.py
Only needed if you add/remove Swift files and prefer not to add them in Xcode's UI.
"""
import hashlib, os, sys

USAGE = """Usage: python3 tools/generate_xcodeproj.py

Regenerates GhostLane.xcodeproj/project.pbxproj (and the shared scheme) from the Swift files
under GhostLane/ and GhostLaneTests/. Run it from anywhere; it finds the repository root itself.
The output is deterministic: running it twice gives identical files.

Options:
  -h, --help   show this help and exit without writing anything

Any other argument is an error (nothing is written).
"""

if len(sys.argv) > 1:
    if sys.argv[1:] in (["-h"], ["--help"]):
        print(USAGE)
        sys.exit(0)
    sys.stderr.write("generate_xcodeproj.py: unknown argument(s): %s\n\n%s\n" % (" ".join(sys.argv[1:]), USAGE))
    sys.exit(2)

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP = "GhostLane"
TESTS = "GhostLaneTests"
# XCUITest target (screenshots + layout assertions); run by its own scheme GhostLaneUITests, not by GhostLane's.
UITESTS = "GhostLaneUITests"
BUNDLE_ID = "com.ghostlane.mini"
TEAM_ID = "4HK3V25X32"

# Swift packages for the app target (keep in sync with `packages:` in project.yml).
# Google Mobile Ads SDK (AdMob), up to next major from 13.12.0.
PACKAGES = [
    {
        "name": "swift-package-manager-google-mobile-ads",
        "url": "https://github.com/googleads/swift-package-manager-google-mobile-ads.git",
        "minimum": "13.12.0",
        "products": ["GoogleMobileAds"],
    },
]
# Local StoreKit testing config referenced by the shared scheme's Run action (path from the repo root).
STOREKIT_CONFIG = "StoreKit/RemoveAds.storekit"

def uid(key):
    return hashlib.md5(key.encode()).hexdigest()[:24].upper()

def swift_files(folder):
    out = []
    for dp, _, fs in os.walk(os.path.join(ROOT, folder)):
        for f in fs:
            if f.endswith(".swift"):
                out.append(os.path.relpath(os.path.join(dp, f), ROOT))
    return sorted(out)

def resource_files(folder):
    """Privacy manifests in the app folder root are bundled as resources."""
    out = []
    for f in sorted(os.listdir(os.path.join(ROOT, folder))):
        if f.endswith(".xcprivacy"):
            out.append(os.path.join(folder, f))
    return out

app_sources = swift_files(APP)
app_resources = resource_files(APP)
test_sources = swift_files(TESTS)
ui_sources = swift_files(UITESTS)

objs = []  # (id, comment, body)
def add(i, comment, body):
    objs.append((i, comment, body))

# ---- file references
file_ref = {}
def ref_for(path):
    return file_ref.setdefault(path, uid("fileref:" + path))

build_file = {}
def bf_for(path, phase):
    return build_file.setdefault((path, phase), uid("bf:%s:%s" % (path, phase)))

def file_type(path):
    if path.endswith(".swift"): return "sourcecode.swift"
    if path.endswith(".plist"): return "text.plist.xml"
    if path.endswith(".xcassets"): return "folder.assetcatalog"
    if path.endswith(".xcprivacy"): return "text.xml"
    return "text"

def q(s):
    import re
    return s if re.fullmatch(r"[A-Za-z0-9_.]+", s) else '"%s"' % s

# ---- group tree
def build_tree(paths):
    tree = {}
    for p in paths:
        parts = p.split(os.sep)
        node = tree
        for part in parts[:-1]:
            node = node.setdefault(part, {})
        node[parts[-1]] = None
    return tree

app_paths = app_sources + [APP + "/Info.plist", APP + "/Assets.xcassets"] + app_resources
tree = build_tree(app_paths + test_sources + ui_sources)

group_ids = {}
def emit_group(path_prefix, name, node, is_root=False):
    gid = group_ids.setdefault(path_prefix, uid("group:" + path_prefix))
    children = []
    for child in sorted(node.keys(), key=lambda k: (node[k] is None, k)):
        cpath = os.path.join(path_prefix, child) if path_prefix else child
        if node[child] is None:
            children.append("%s /* %s */" % (ref_for(cpath), child))
        else:
            cid = emit_group(cpath, child, node[child])
            children.append("%s /* %s */" % (cid, child))
    kids = ",\n".join("\t\t\t\t" + c for c in children)
    add(gid, name, "isa = PBXGroup;\n\t\t\tchildren = (\n%s\n\t\t\t);\n\t\t\tpath = %s;\n\t\t\tsourceTree = \"<group>\";" % (kids, q(name)))
    return gid

app_group = emit_group(APP, APP, tree[APP])
tests_group = emit_group(TESTS, TESTS, tree[TESTS])
ui_group = emit_group(UITESTS, UITESTS, tree[UITESTS])

for p in app_paths + test_sources + ui_sources:
    name = os.path.basename(p)
    add(ref_for(p), name, "isa = PBXFileReference;%s lastKnownFileType = %s; path = %s; sourceTree = \"<group>\";" % (
        "" if not p.endswith(".xcassets") else "", file_type(p), q(name)))

prod_app = uid("product:app")
prod_tests = uid("product:tests")
prod_ui = uid("product:uitests")
add(prod_ui, UITESTS + ".xctest", "isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = GhostLaneUITests.xctest; sourceTree = BUILT_PRODUCTS_DIR;")
add(prod_app, APP + ".app", "isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = GhostLane.app; sourceTree = BUILT_PRODUCTS_DIR;")
add(prod_tests, TESTS + ".xctest", "isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = GhostLaneTests.xctest; sourceTree = BUILT_PRODUCTS_DIR;")

products_group = uid("group:products")
add(products_group, "Products", "isa = PBXGroup;\n\t\t\tchildren = (\n\t\t\t\t%s /* GhostLane.app */,\n\t\t\t\t%s /* GhostLaneTests.xctest */,\n\t\t\t\t%s /* GhostLaneUITests.xctest */,\n\t\t\t);\n\t\t\tname = Products;\n\t\t\tsourceTree = \"<group>\";" % (prod_app, prod_tests, prod_ui))

main_group = uid("group:main")
add(main_group, "", "isa = PBXGroup;\n\t\t\tchildren = (\n\t\t\t\t%s /* GhostLane */,\n\t\t\t\t%s /* GhostLaneTests */,\n\t\t\t\t%s /* GhostLaneUITests */,\n\t\t\t\t%s /* Products */,\n\t\t\t);\n\t\t\tsourceTree = \"<group>\";" % (app_group, tests_group, ui_group, products_group))

# ---- build files + phases
def phase(kind, key, files, comment):
    pid = uid("phase:" + key)
    lines = []
    for p in files:
        b = bf_for(p, key)
        add(b, "%s in %s" % (os.path.basename(p), comment),
            "isa = PBXBuildFile; fileRef = %s /* %s */;" % (ref_for(p), os.path.basename(p)))
        lines.append("\t\t\t\t%s /* %s in %s */," % (b, os.path.basename(p), comment))
    add(pid, comment, "isa = %s;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n%s\n\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;" % (kind, "\n".join(lines)))
    return pid

app_src_phase = phase("PBXSourcesBuildPhase", "app-src", app_sources, "Sources")
app_res_phase = phase("PBXResourcesBuildPhase", "app-res", [APP + "/Assets.xcassets"] + app_resources, "Resources")
# Swift package products linked by the app (PBXBuildFile with productRef, not fileRef).
package_refs = []      # (id, name)
product_deps = []      # (id, productName)
for pkg in PACKAGES:
    rid = uid("pkgref:" + pkg["url"])
    package_refs.append((rid, pkg["name"]))
    add(rid, 'XCRemoteSwiftPackageReference "%s"' % pkg["name"],
        "isa = XCRemoteSwiftPackageReference;\n\t\t\trepositoryURL = \"%s\";\n\t\t\trequirement = {\n\t\t\t\tkind = upToNextMajorVersion;\n\t\t\t\tminimumVersion = %s;\n\t\t\t};" % (pkg["url"], pkg["minimum"]))
    for product in pkg["products"]:
        did = uid("pkgproduct:%s:%s" % (pkg["url"], product))
        product_deps.append((did, product))
        add(did, product, "isa = XCSwiftPackageProductDependency;\n\t\t\tpackage = %s /* XCRemoteSwiftPackageReference \"%s\" */;\n\t\t\tproductName = %s;" % (rid, pkg["name"], product))

app_fw_pid = uid("phase:app-fw")
app_fw_lines = []
for did, product in product_deps:
    b = uid("bf:pkgproduct:%s:app-fw" % product)
    add(b, "%s in Frameworks" % product, "isa = PBXBuildFile; productRef = %s /* %s */;" % (did, product))
    app_fw_lines.append("\t\t\t\t%s /* %s in Frameworks */," % (b, product))
add(app_fw_pid, "Frameworks", "isa = PBXFrameworksBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n%s\n\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;" % "\n".join(app_fw_lines))
app_fw_phase = app_fw_pid
test_src_phase = phase("PBXSourcesBuildPhase", "test-src", test_sources, "Sources")
test_res_phase = phase("PBXResourcesBuildPhase", "test-res", [], "Resources")
test_fw_phase = phase("PBXFrameworksBuildPhase", "test-fw", [], "Frameworks")
ui_src_phase = phase("PBXSourcesBuildPhase", "ui-src", ui_sources, "Sources")
ui_res_phase = phase("PBXResourcesBuildPhase", "ui-res", [], "Resources")
ui_fw_phase = phase("PBXFrameworksBuildPhase", "ui-fw", [], "Frameworks")

# ---- build configurations
def settings(d):
    lines = []
    for k in sorted(d):
        v = d[k]
        if isinstance(v, list):
            lines.append("\t\t\t\t%s = (\n%s\n\t\t\t\t);" % (k, "\n".join("\t\t\t\t\t%s," % q(x) for x in v)))
        else:
            lines.append("\t\t\t\t%s = %s;" % (k, q(str(v))))
    return "\n".join(lines)

def config(key, name, d):
    cid = uid("config:%s:%s" % (key, name))
    add(cid, name, "isa = XCBuildConfiguration;\n\t\t\tbuildSettings = {\n%s\n\t\t\t};\n\t\t\tname = %s;" % (settings(d), name))
    return cid

def config_list(key, comment, cfgs):
    lid = uid("configlist:" + key)
    items = "\n".join("\t\t\t\t%s /* %s */," % (c, n) for c, n in cfgs)
    add(lid, 'Build configuration list for %s' % comment,
        "isa = XCConfigurationList;\n\t\t\tbuildConfigurations = (\n%s\n\t\t\t);\n\t\t\tdefaultConfigurationIsVisible = 0;\n\t\t\tdefaultConfigurationName = Release;" % items)
    return lid

common = {
    "ALWAYS_SEARCH_USER_PATHS": "NO",
    "CLANG_ANALYZER_NONNULL": "YES",
    "CLANG_CXX_LANGUAGE_STANDARD": "gnu++20",
    "CLANG_ENABLE_MODULES": "YES",
    "CLANG_ENABLE_OBJC_ARC": "YES",
    "COPY_PHASE_STRIP": "NO",
    "ENABLE_STRICT_OBJC_MSGSEND": "YES",
    "GCC_C_LANGUAGE_STANDARD": "gnu17",
    "GCC_NO_COMMON_BLOCKS": "YES",
    "IPHONEOS_DEPLOYMENT_TARGET": "17.0",
    "SDKROOT": "iphoneos",
    "SWIFT_VERSION": "5.0",
    "SWIFT_STRICT_CONCURRENCY": "minimal",
    "MTL_FAST_MATH": "YES",
}
proj_debug = dict(common, **{
    "DEBUG_INFORMATION_FORMAT": "dwarf",
    "ENABLE_TESTABILITY": "YES",
    "GCC_DYNAMIC_NO_PIC": "NO",
    "GCC_OPTIMIZATION_LEVEL": "0",
    "GCC_PREPROCESSOR_DEFINITIONS": ["DEBUG=1", "$(inherited)"],
    "MTL_ENABLE_DEBUG_INFO": "INCLUDE_SOURCE",
    "ONLY_ACTIVE_ARCH": "YES",
    "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG",
    "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
})
proj_release = dict(common, **{
    "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym",
    "ENABLE_NS_ASSERTIONS": "NO",
    "MTL_ENABLE_DEBUG_INFO": "NO",
    "SWIFT_COMPILATION_MODE": "wholemodule",
    "VALIDATE_PRODUCT": "YES",
})
app_common = {
    "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
    "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
    "CODE_SIGN_STYLE": "Automatic",
    "CURRENT_PROJECT_VERSION": "1",
    "DEVELOPMENT_TEAM": TEAM_ID,
    "ENABLE_PREVIEWS": "YES",
    "GENERATE_INFOPLIST_FILE": "NO",
    "INFOPLIST_FILE": "GhostLane/Info.plist",
    "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks"],
    "MARKETING_VERSION": "1.0",
    # Google Mobile Ads uses Objective-C categories; -ObjC makes sure they are linked.
    "OTHER_LDFLAGS": ["$(inherited)", "-ObjC"],
    "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_ID,
    "PRODUCT_NAME": "$(TARGET_NAME)",
    "SWIFT_EMIT_LOC_STRINGS": "YES",
    "TARGETED_DEVICE_FAMILY": "1",
    "VERSIONING_SYSTEM": "apple-generic",
}
test_common = {
    "BUNDLE_LOADER": "$(TEST_HOST)",
    "CODE_SIGN_STYLE": "Automatic",
    "CURRENT_PROJECT_VERSION": "1",
    "DEVELOPMENT_TEAM": TEAM_ID,
    "GENERATE_INFOPLIST_FILE": "YES",
    "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks", "@loader_path/Frameworks"],
    "MARKETING_VERSION": "1.0",
    "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_ID + ".tests",
    "PRODUCT_NAME": "$(TARGET_NAME)",
    "SWIFT_EMIT_LOC_STRINGS": "NO",
    "TARGETED_DEVICE_FAMILY": "1",
    "TEST_HOST": "$(BUILT_PRODUCTS_DIR)/GhostLane.app/GhostLane",
}

ui_common = {
    "CODE_SIGN_STYLE": "Automatic",
    "CURRENT_PROJECT_VERSION": "1",
    "DEVELOPMENT_TEAM": TEAM_ID,
    "GENERATE_INFOPLIST_FILE": "YES",
    "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks", "@loader_path/Frameworks"],
    "MARKETING_VERSION": "1.0",
    "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_ID + ".uitests",
    "PRODUCT_NAME": "$(TARGET_NAME)",
    "SWIFT_EMIT_LOC_STRINGS": "NO",
    "TARGETED_DEVICE_FAMILY": "1",
    "TEST_TARGET_NAME": APP,
}

proj_cfgs = config_list("project", 'PBXProject "GhostLane"',
    [(config("project", "Debug", proj_debug), "Debug"), (config("project", "Release", proj_release), "Release")])
app_cfgs = config_list("app", 'PBXNativeTarget "GhostLane"',
    [(config("app", "Debug", app_common), "Debug"), (config("app", "Release", app_common), "Release")])
test_cfgs = config_list("tests", 'PBXNativeTarget "GhostLaneTests"',
    [(config("tests", "Debug", test_common), "Debug"), (config("tests", "Release", test_common), "Release")])

ui_cfgs = config_list("uitests", 'PBXNativeTarget "GhostLaneUITests"',
    [(config("uitests", "Debug", ui_common), "Debug"), (config("uitests", "Release", ui_common), "Release")])

# ---- targets
app_target = uid("target:app")
test_target = uid("target:tests")
ui_target = uid("target:uitests")
project = uid("project")
proxy = uid("proxy")
dep = uid("dependency")
ui_proxy = uid("proxy:uitests")
ui_dep = uid("dependency:uitests")

add(app_target, "GhostLane", "isa = PBXNativeTarget;\n\t\t\tbuildConfigurationList = %s;\n\t\t\tbuildPhases = (\n\t\t\t\t%s /* Sources */,\n\t\t\t\t%s /* Frameworks */,\n\t\t\t\t%s /* Resources */,\n\t\t\t);\n\t\t\tbuildRules = (\n\t\t\t);\n\t\t\tdependencies = (\n\t\t\t);\n\t\t\tname = GhostLane;\n\t\t\tpackageProductDependencies = (\n%s\n\t\t\t);\n\t\t\tproductName = GhostLane;\n\t\t\tproductReference = %s /* GhostLane.app */;\n\t\t\tproductType = \"com.apple.product-type.application\";" % (app_cfgs, app_src_phase, app_fw_phase, app_res_phase, "\n".join("\t\t\t\t%s /* %s */," % (d, n) for d, n in product_deps), prod_app))
add(test_target, "GhostLaneTests", "isa = PBXNativeTarget;\n\t\t\tbuildConfigurationList = %s;\n\t\t\tbuildPhases = (\n\t\t\t\t%s /* Sources */,\n\t\t\t\t%s /* Frameworks */,\n\t\t\t\t%s /* Resources */,\n\t\t\t);\n\t\t\tbuildRules = (\n\t\t\t);\n\t\t\tdependencies = (\n\t\t\t\t%s /* PBXTargetDependency */,\n\t\t\t);\n\t\t\tname = GhostLaneTests;\n\t\t\tproductName = GhostLaneTests;\n\t\t\tproductReference = %s /* GhostLaneTests.xctest */;\n\t\t\tproductType = \"com.apple.product-type.bundle.unit-test\";" % (test_cfgs, test_src_phase, test_fw_phase, test_res_phase, dep, prod_tests))
add(proxy, "PBXContainerItemProxy", "isa = PBXContainerItemProxy;\n\t\t\tcontainerPortal = %s /* Project object */;\n\t\t\tproxyType = 1;\n\t\t\tremoteGlobalIDString = %s;\n\t\t\tremoteInfo = GhostLane;" % (project, app_target))
add(dep, "PBXTargetDependency", "isa = PBXTargetDependency;\n\t\t\ttarget = %s /* GhostLane */;\n\t\t\ttargetProxy = %s /* PBXContainerItemProxy */;" % (app_target, proxy))
add(ui_target, "GhostLaneUITests", "isa = PBXNativeTarget;\n\t\t\tbuildConfigurationList = %s;\n\t\t\tbuildPhases = (\n\t\t\t\t%s /* Sources */,\n\t\t\t\t%s /* Frameworks */,\n\t\t\t\t%s /* Resources */,\n\t\t\t);\n\t\t\tbuildRules = (\n\t\t\t);\n\t\t\tdependencies = (\n\t\t\t\t%s /* PBXTargetDependency */,\n\t\t\t);\n\t\t\tname = GhostLaneUITests;\n\t\t\tproductName = GhostLaneUITests;\n\t\t\tproductReference = %s /* GhostLaneUITests.xctest */;\n\t\t\tproductType = \"com.apple.product-type.bundle.ui-testing\";" % (ui_cfgs, ui_src_phase, ui_fw_phase, ui_res_phase, ui_dep, prod_ui))
add(ui_proxy, "PBXContainerItemProxy", "isa = PBXContainerItemProxy;\n\t\t\tcontainerPortal = %s /* Project object */;\n\t\t\tproxyType = 1;\n\t\t\tremoteGlobalIDString = %s;\n\t\t\tremoteInfo = GhostLane;" % (project, app_target))
add(ui_dep, "PBXTargetDependency", "isa = PBXTargetDependency;\n\t\t\ttarget = %s /* GhostLane */;\n\t\t\ttargetProxy = %s /* PBXContainerItemProxy */;" % (app_target, ui_proxy))
add(project, "Project object", "isa = PBXProject;\n\t\t\tattributes = {\n\t\t\t\tBuildIndependentTargetsInParallel = 1;\n\t\t\t\tLastSwiftUpdateCheck = 1500;\n\t\t\t\tLastUpgradeCheck = 1500;\n\t\t\t\tTargetAttributes = {\n\t\t\t\t\t%s = {\n\t\t\t\t\t\tCreatedOnToolsVersion = 15.0;\n\t\t\t\t\t};\n\t\t\t\t\t%s = {\n\t\t\t\t\t\tCreatedOnToolsVersion = 15.0;\n\t\t\t\t\t\tTestTargetID = %s;\n\t\t\t\t\t};\n\t\t\t\t\t%s = {\n\t\t\t\t\t\tCreatedOnToolsVersion = 15.0;\n\t\t\t\t\t\tTestTargetID = %s;\n\t\t\t\t\t};\n\t\t\t\t};\n\t\t\t};\n\t\t\tbuildConfigurationList = %s;\n\t\t\tcompatibilityVersion = \"Xcode 14.0\";\n\t\t\tdevelopmentRegion = en;\n\t\t\thasScannedForEncodings = 0;\n\t\t\tknownRegions = (\n\t\t\t\ten,\n\t\t\t\tBase,\n\t\t\t);\n\t\t\tmainGroup = %s;\n\t\t\tpackageReferences = (\n%s\n\t\t\t);\n\t\t\tproductRefGroup = %s /* Products */;\n\t\t\tprojectDirPath = \"\";\n\t\t\tprojectRoot = \"\";\n\t\t\ttargets = (\n\t\t\t\t%s /* GhostLane */,\n\t\t\t\t%s /* GhostLaneTests */,\n\t\t\t\t%s /* GhostLaneUITests */,\n\t\t\t);" % (app_target, test_target, app_target, ui_target, app_target, proj_cfgs, main_group, "\n".join("\t\t\t\t%s /* XCRemoteSwiftPackageReference \"%s\" */," % (r, n) for r, n in package_refs), products_group, app_target, test_target, ui_target))

# ---- serialize
sections = [
    "PBXBuildFile", "PBXContainerItemProxy", "PBXFileReference", "PBXFrameworksBuildPhase", "PBXGroup",
    "PBXNativeTarget", "PBXProject", "PBXResourcesBuildPhase", "PBXSourcesBuildPhase",
    "PBXTargetDependency", "XCBuildConfiguration", "XCConfigurationList",
    "XCRemoteSwiftPackageReference", "XCSwiftPackageProductDependency",
]
out = ["// !$*UTF8*$!", "{", "\tarchiveVersion = 1;", "\tclasses = {", "\t};", "\tobjectVersion = 56;", "\tobjects = {", ""]
for sec in sections:
    items = [(i, c, b) for (i, c, b) in objs if b.startswith("isa = %s;" % sec)]
    if not items:
        continue
    out.append("/* Begin %s section */" % sec)
    for i, c, b in sorted(items, key=lambda t: t[0]):
        label = (" /* %s */" % c) if c else ""
        if sec in ("PBXBuildFile", "PBXFileReference"):
            out.append("\t\t%s%s = {%s};" % (i, label, b))
        else:
            out.append("\t\t%s%s = {\n\t\t\t%s\n\t\t};" % (i, label, b))
    out.append("/* End %s section */" % sec)
    out.append("")
out += ["\t};", "\trootObject = %s /* Project object */;" % project, "}", ""]

proj_dir = os.path.join(ROOT, "GhostLane.xcodeproj")
os.makedirs(proj_dir, exist_ok=True)
with open(os.path.join(proj_dir, "project.pbxproj"), "w") as f:
    f.write("\n".join(out))

# ---- shared scheme
scheme_dir = os.path.join(proj_dir, "xcshareddata", "xcschemes")
os.makedirs(scheme_dir, exist_ok=True)
scheme = '''<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1500"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "%(app)s"
               BuildableName = "GhostLane.app"
               BlueprintName = "GhostLane"
               ReferencedContainer = "container:GhostLane.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      shouldUseLaunchSchemeArgsEnv = "YES">
      <Testables>
         <TestableReference
            skipped = "NO">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "%(tests)s"
               BuildableName = "GhostLaneTests.xctest"
               BlueprintName = "GhostLaneTests"
               ReferencedContainer = "container:GhostLane.xcodeproj">
            </BuildableReference>
         </TestableReference>
      </Testables>
   </TestAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "%(app)s"
            BuildableName = "GhostLane.app"
            BlueprintName = "GhostLane"
            ReferencedContainer = "container:GhostLane.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
      <StoreKitConfigurationFileReference
         identifier = "../../%(storekit)s">
      </StoreKitConfigurationFileReference>
   </LaunchAction>
   <ProfileAction
      buildConfiguration = "Release"
      shouldUseLaunchSchemeArgsEnv = "YES"
      savedToolIdentifier = ""
      useCustomWorkingDirectory = "NO"
      debugDocumentVersioning = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "%(app)s"
            BuildableName = "GhostLane.app"
            BlueprintName = "GhostLane"
            ReferencedContainer = "container:GhostLane.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction
      buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction
      buildConfiguration = "Release"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
''' % {"app": app_target, "tests": test_target, "storekit": STOREKIT_CONFIG}
with open(os.path.join(scheme_dir, "GhostLane.xcscheme"), "w") as f:
    f.write(scheme)

# ---- UI-test scheme (ios-ui-screenshots workflow). Separate from GhostLane so the simulator-build workflow's unit
# tests never wait for UI tests.
ui_scheme = '''<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1500"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "NO"
            buildForArchiving = "NO"
            buildForAnalyzing = "NO">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "%(app)s"
               BuildableName = "GhostLane.app"
               BlueprintName = "GhostLane"
               ReferencedContainer = "container:GhostLane.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      shouldUseLaunchSchemeArgsEnv = "YES">
      <Testables>
         <TestableReference
            skipped = "NO">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "%(ui)s"
               BuildableName = "GhostLaneUITests.xctest"
               BlueprintName = "GhostLaneUITests"
               ReferencedContainer = "container:GhostLane.xcodeproj">
            </BuildableReference>
         </TestableReference>
      </Testables>
   </TestAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "%(app)s"
            BuildableName = "GhostLane.app"
            BlueprintName = "GhostLane"
            ReferencedContainer = "container:GhostLane.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
</Scheme>
''' % {"app": app_target, "ui": ui_target}
with open(os.path.join(scheme_dir, "GhostLaneUITests.xcscheme"), "w") as f:
    f.write(ui_scheme)
print("Generated project with %d app sources, %d test sources, %d UI-test sources" % (
    len(app_sources), len(test_sources), len(ui_sources)))
