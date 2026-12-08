#!/usr/bin/env python3
"""Write ThrowBack.xcodeproj/project.pbxproj for Xcode 3.1 (the G5's Xcode 3.1.4).

The project lists every .m/.c/.h in app/ and core/ (not core/test), and copies the app
icon (app/*.icns) into Resources. Rerun after adding or removing source files:
  tools/gen-xcodeproj.py
Object IDs are derived from names, so regenerating gives the same file.
"""
import hashlib
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PROJECT = "ThrowBack"            # ThrowBack.xcodeproj and its target
PRODUCT = "ThrowBack Client"     # the app: "ThrowBack Client.app"
GROUPS = ["app", "core"]
FRAMEWORKS = ["Cocoa", "Security"]    # Security: bookmark passwords in the keychain

FILE_TYPES = {
    ".m": "sourcecode.c.objc",
    ".c": "sourcecode.c.c",
    ".h": "sourcecode.c.h",
    ".plist": "text.plist.xml",
    ".icns": "image.icns",
}
RESOURCES = (".icns",)           # copied into the app's Resources


def oid(*parts):
    return hashlib.md5("/".join(parts).encode()).hexdigest()[:24].upper()


def q(s):
    """Quote a pbxproj string when needed."""
    if s and all(c.isalnum() or c in "._/" for c in s):
        return s
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def main():
    files = {}   # group -> [filename]
    for g in GROUPS:
        names = sorted(n for n in os.listdir(os.path.join(ROOT, g))
                       if os.path.splitext(n)[1] in FILE_TYPES)
        files[g] = names

    proj = oid("project")
    main_group = oid("group", "main")
    products_group = oid("group", "Products")
    frameworks_group = oid("group", "Frameworks")
    target = oid("target", PROJECT)
    product_ref = oid("product", PRODUCT)
    fw = {name: (oid("framework", name), oid("build", name)) for name in FRAMEWORKS}
    phase_sources = oid("phase", "sources")
    phase_frameworks = oid("phase", "frameworks")
    phase_resources = oid("phase", "resources")
    proj_configs = oid("configlist", "project")
    target_configs = oid("configlist", "target")
    cfg = {(scope, name): oid("config", scope, name)
           for scope in ("project", "target") for name in ("Debug", "Release")}

    out = []
    w = out.append
    w("// !$*UTF8*$!")
    w("{")
    w("\tarchiveVersion = 1;")
    w("\tclasses = {")
    w("\t};")
    w("\tobjectVersion = 45;")
    w("\tobjects = {")
    w("")

    sources = []   # (build id, file id, name)
    resources = []
    w("/* Begin PBXBuildFile section */")
    for g in GROUPS:
        for n in files[g]:
            ext = os.path.splitext(n)[1]
            if ext in (".m", ".c"):
                b, f = oid("build", g, n), oid("file", g, n)
                sources.append((b, f, n))
                w(f"\t\t{b} /* {n} in Sources */ = {{isa = PBXBuildFile; fileRef = {f} /* {n} */; }};")
            elif ext in RESOURCES:
                b, f = oid("build", g, n), oid("file", g, n)
                resources.append((b, f, n))
                w(f"\t\t{b} /* {n} in Resources */ = {{isa = PBXBuildFile; fileRef = {f} /* {n} */; }};")
    for name, (ref, build) in fw.items():
        w(f"\t\t{build} /* {name}.framework in Frameworks */ = {{isa = PBXBuildFile; "
          f"fileRef = {ref} /* {name}.framework */; }};")
    w("/* End PBXBuildFile section */")
    w("")

    w("/* Begin PBXFileReference section */")
    for g in GROUPS:
        for n in files[g]:
            ext = os.path.splitext(n)[1]
            enc = "" if ext in RESOURCES else "fileEncoding = 4; "
            w(f"\t\t{oid('file', g, n)} /* {n} */ = {{isa = PBXFileReference; {enc}"
              f"lastKnownFileType = {FILE_TYPES[ext]}; path = {q(n)}; sourceTree = \"<group>\"; }};")
    for name, (ref, build) in fw.items():
        w(f"\t\t{ref} /* {name}.framework */ = {{isa = PBXFileReference; lastKnownFileType = "
          f"wrapper.framework; name = {name}.framework; path = /System/Library/Frameworks/{name}.framework; "
          f"sourceTree = \"<absolute>\"; }};")
    w(f"\t\t{product_ref} /* {PRODUCT}.app */ = {{isa = PBXFileReference; explicitFileType = "
      f"wrapper.application; includeInIndex = 0; path = {q(PRODUCT + '.app')}; "
      f"sourceTree = BUILT_PRODUCTS_DIR; }};")
    w("/* End PBXFileReference section */")
    w("")

    w("/* Begin PBXFrameworksBuildPhase section */")
    w(f"\t\t{phase_frameworks} /* Frameworks */ = {{")
    w("\t\t\tisa = PBXFrameworksBuildPhase;")
    w("\t\t\tbuildActionMask = 2147483647;")
    w("\t\t\tfiles = (")
    for name, (ref, build) in fw.items():
        w(f"\t\t\t\t{build} /* {name}.framework in Frameworks */,")
    w("\t\t\t);")
    w("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
    w("\t\t};")
    w("/* End PBXFrameworksBuildPhase section */")
    w("")

    w("/* Begin PBXGroup section */")
    w(f"\t\t{main_group} = {{")
    w("\t\t\tisa = PBXGroup;")
    w("\t\t\tchildren = (")
    for g in GROUPS:
        w(f"\t\t\t\t{oid('group', g)} /* {g} */,")
    w(f"\t\t\t\t{frameworks_group} /* Frameworks */,")
    w(f"\t\t\t\t{products_group} /* Products */,")
    w("\t\t\t);")
    w("\t\t\tsourceTree = \"<group>\";")
    w("\t\t};")
    for g in GROUPS:
        w(f"\t\t{oid('group', g)} /* {g} */ = {{")
        w("\t\t\tisa = PBXGroup;")
        w("\t\t\tchildren = (")
        for n in files[g]:
            w(f"\t\t\t\t{oid('file', g, n)} /* {n} */,")
        w("\t\t\t);")
        w(f"\t\t\tpath = {g};")
        w("\t\t\tsourceTree = \"<group>\";")
        w("\t\t};")
    w(f"\t\t{frameworks_group} /* Frameworks */ = {{")
    w("\t\t\tisa = PBXGroup;")
    w("\t\t\tchildren = (\n" + "".join(f"\t\t\t\t{ref} /* {name}.framework */,\n"
                                         for name, (ref, build) in fw.items()) + "\t\t\t);")
    w("\t\t\tname = Frameworks;")
    w("\t\t\tsourceTree = \"<group>\";")
    w("\t\t};")
    w(f"\t\t{products_group} /* Products */ = {{")
    w("\t\t\tisa = PBXGroup;")
    w(f"\t\t\tchildren = (\n\t\t\t\t{product_ref} /* {PRODUCT}.app */,\n\t\t\t);")
    w("\t\t\tname = Products;")
    w("\t\t\tsourceTree = \"<group>\";")
    w("\t\t};")
    w("/* End PBXGroup section */")
    w("")

    w("/* Begin PBXNativeTarget section */")
    w(f"\t\t{target} /* {PROJECT} */ = {{")
    w("\t\t\tisa = PBXNativeTarget;")
    w(f"\t\t\tbuildConfigurationList = {target_configs} /* Build configuration list for PBXNativeTarget \"{PROJECT}\" */;")
    w("\t\t\tbuildPhases = (")
    w(f"\t\t\t\t{phase_resources} /* Resources */,")
    w(f"\t\t\t\t{phase_sources} /* Sources */,")
    w(f"\t\t\t\t{phase_frameworks} /* Frameworks */,")
    w("\t\t\t);")
    w("\t\t\tbuildRules = (\n\t\t\t);")
    w("\t\t\tdependencies = (\n\t\t\t);")
    w(f"\t\t\tname = {q(PROJECT)};")
    w("\t\t\tproductInstallPath = \"$(HOME)/Applications\";")
    w(f"\t\t\tproductName = {q(PRODUCT)};")
    w(f"\t\t\tproductReference = {product_ref} /* {PRODUCT}.app */;")
    w("\t\t\tproductType = \"com.apple.product-type.application\";")
    w("\t\t};")
    w("/* End PBXNativeTarget section */")
    w("")

    w("/* Begin PBXProject section */")
    w(f"\t\t{proj} /* Project object */ = {{")
    w("\t\t\tisa = PBXProject;")
    w(f"\t\t\tbuildConfigurationList = {proj_configs} /* Build configuration list for PBXProject \"{PROJECT}\" */;")
    w("\t\t\tcompatibilityVersion = \"Xcode 3.1\";")
    w("\t\t\thasScannedForEncodings = 1;")
    w(f"\t\t\tmainGroup = {main_group};")
    w(f"\t\t\tproductRefGroup = {products_group} /* Products */;")
    w("\t\t\tprojectDirPath = \"\";")
    w("\t\t\tprojectRoot = \"\";")
    w(f"\t\t\ttargets = (\n\t\t\t\t{target} /* {PROJECT} */,\n\t\t\t);")
    w("\t\t};")
    w("/* End PBXProject section */")
    w("")

    w("/* Begin PBXResourcesBuildPhase section */")
    w(f"\t\t{phase_resources} /* Resources */ = {{")
    w("\t\t\tisa = PBXResourcesBuildPhase;")
    w("\t\t\tbuildActionMask = 2147483647;")
    w("\t\t\tfiles = (")
    for b, f, n in resources:
        w(f"\t\t\t\t{b} /* {n} in Resources */,")
    w("\t\t\t);")
    w("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
    w("\t\t};")
    w("/* End PBXResourcesBuildPhase section */")
    w("")

    w("/* Begin PBXSourcesBuildPhase section */")
    w(f"\t\t{phase_sources} /* Sources */ = {{")
    w("\t\t\tisa = PBXSourcesBuildPhase;")
    w("\t\t\tbuildActionMask = 2147483647;")
    w("\t\t\tfiles = (")
    for b, f, n in sources:
        w(f"\t\t\t\t{b} /* {n} in Sources */,")
    w("\t\t\t);")
    w("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
    w("\t\t};")
    w("/* End PBXSourcesBuildPhase section */")
    w("")

    common_project = {
        "ARCHS": "ppc",
        "SDKROOT": "$(DEVELOPER_SDK_DIR)/MacOSX10.5.sdk",
        "MACOSX_DEPLOYMENT_TARGET": "10.5",
        "GCC_VERSION": "4.0",
        "GCC_MODEL_TUNING": "G5",
        "GCC_C_LANGUAGE_STANDARD": "gnu99",
        "GCC_ENABLE_OBJC_EXCEPTIONS": "YES",
        "GCC_WARN_ABOUT_RETURN_TYPE": "YES",
        "GCC_WARN_UNUSED_VARIABLE": "YES",
        "WARNING_CFLAGS": "-Wall",
        "PREBINDING": "NO",
    }
    project_settings = {
        # Debug builds are io.github.tagban.throwback-client.debug (see app/Info.plist), so
        # testing them never touches the settings, caches or running copy of the real app.
        "Debug": dict(common_project, GCC_OPTIMIZATION_LEVEL="0", COPY_PHASE_STRIP="NO",
                      GCC_PREPROCESSOR_DEFINITIONS="HL_DEV_HOOKS=1", HL_BUNDLE_ID_SUFFIX=".debug"),
        "Release": dict(common_project, GCC_OPTIMIZATION_LEVEL="2", COPY_PHASE_STRIP="YES",
                        HL_BUNDLE_ID_SUFFIX=""),
    }
    target_common = {
        "PRODUCT_NAME": PRODUCT,
        "INFOPLIST_FILE": "app/Info.plist",
        "INSTALL_PATH": "$(HOME)/Applications",
        "HEADER_SEARCH_PATHS": ["$(SRCROOT)/core", "$(SRCROOT)/app"],
        "GCC_PRECOMPILE_PREFIX_HEADER": "NO",
    }

    def settings_block(d):
        lines = []
        for k in sorted(d):
            v = d[k]
            if isinstance(v, list):
                inner = "".join(f"\t\t\t\t\t{q(x)},\n" for x in v)
                lines.append(f"\t\t\t\t{k} = (\n{inner}\t\t\t\t);")
            else:
                lines.append(f"\t\t\t\t{k} = {q(v)};")
        return "\n".join(lines)

    w("/* Begin XCBuildConfiguration section */")
    for scope in ("project", "target"):
        for name in ("Debug", "Release"):
            d = project_settings[name] if scope == "project" else target_common
            w(f"\t\t{cfg[(scope, name)]} /* {name} */ = {{")
            w("\t\t\tisa = XCBuildConfiguration;")
            w("\t\t\tbuildSettings = {")
            w(settings_block(d))
            w("\t\t\t};")
            w(f"\t\t\tname = {name};")
            w("\t\t};")
    w("/* End XCBuildConfiguration section */")
    w("")

    w("/* Begin XCConfigurationList section */")
    for scope, lid, label in (("project", proj_configs, f'PBXProject "{PROJECT}"'),
                              ("target", target_configs, f'PBXNativeTarget "{PROJECT}"')):
        w(f"\t\t{lid} /* Build configuration list for {label} */ = {{")
        w("\t\t\tisa = XCConfigurationList;")
        w("\t\t\tbuildConfigurations = (")
        for name in ("Debug", "Release"):
            w(f"\t\t\t\t{cfg[(scope, name)]} /* {name} */,")
        w("\t\t\t);")
        w("\t\t\tdefaultConfigurationIsVisible = 0;")
        w("\t\t\tdefaultConfigurationName = Release;")
        w("\t\t};")
    w("/* End XCConfigurationList section */")
    w("\t};")
    w(f"\trootObject = {proj} /* Project object */;")
    w("}")

    path = os.path.join(ROOT, f"{PROJECT}.xcodeproj", "project.pbxproj")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write("\n".join(out) + "\n")
    print(f"wrote {os.path.relpath(path, ROOT)}: {len(sources)} sources, {len(resources)} resources")


if __name__ == "__main__":
    sys.exit(main())
