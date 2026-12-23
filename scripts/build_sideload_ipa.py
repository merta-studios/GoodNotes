#!/usr/bin/env python3
"""Build an unsigned, Sideloadly-ready Release .ipa from the GoodNotesBetaV<N>.swiftpm app.

This script generates an ephemeral Xcode project in a temporary directory (never touching
the repository working tree), compiles a native arm64 Release iphoneos .app with full
compiler optimizations (-O) and compiled ToolIcons.xcassets (including AppIcon), verifies
the bundle, and zips Payload/<AppName>.app into a standard .ipa archive.
"""

from __future__ import annotations

import argparse
import hashlib
import os
import plistlib
import shutil
import subprocess
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

# Single constant Bundle ID and .app bundle name across ALL versions so Free Apple IDs
# under Sideloadly only ever register 1 App ID slot (reused across V177, V178, ...),
# never burning the 10-App-IDs-per-7-days limit.
FIXED_BUNDLE_ID = "de.mertastudios.goodnotes.betav29"
FIXED_APP_BUNDLE_NAME = "GoodNotesBeta"
# V201 (#6): the home-screen / app-switcher name. This script USED to force "GoodNotes"
# into CFBundleDisplayName, overwriting Info.plist on every IPA build ("Die App heißt
# immer noch GoodNotes" — the plist edit could never win). Now the true product name.
FIXED_DISPLAY_NAME = "GoodNotes Advanced"


def pbx_id(seed: str) -> str:
    """Return a deterministic 24-character uppercase hex Xcode object ID."""
    return hashlib.sha1(seed.encode("utf-8")).hexdigest()[:24].upper()


def read_repo_version() -> str:
    version = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
    if not version.isdigit():
        raise SystemExit(f"Invalid VERSION file content: {version!r}")
    return version


def build_merged_info_plist(
    swiftpm_dir: Path,
    app_name: str,
    version: str,
    bundle_id: str,
    out_plist: Path,
) -> None:
    base_plist_path = swiftpm_dir / "Info.plist"
    if base_plist_path.is_file():
        with base_plist_path.open("rb") as f:
            plist_data = plistlib.load(f)
    else:
        plist_data = {}

    defaults = {
        "CFBundleDevelopmentRegion": "de",
        "CFBundleDisplayName": app_name,
        "CFBundleExecutable": "$(EXECUTABLE_NAME)",
        "CFBundleIdentifier": "$(PRODUCT_BUNDLE_IDENTIFIER)",
        "CFBundleInfoDictionaryVersion": "6.0",
        "CFBundleName": "$(PRODUCT_NAME)",
        "CFBundlePackageType": "APPL",
        "CFBundleShortVersionString": f"{version}.0",
        "CFBundleVersion": version,
        "LSRequiresIPhoneOS": True,
        "UIApplicationSupportsIndirectInputEvents": True,
        "UILaunchScreen": {},
        "UIRequiresFullScreen": False,
        "UIStatusBarHidden": True,
        "UIViewControllerBasedStatusBarAppearance": False,
        "UISupportedInterfaceOrientations": [
            "UIInterfaceOrientationPortrait",
            "UIInterfaceOrientationLandscapeLeft",
            "UIInterfaceOrientationLandscapeRight",
        ],
        "UISupportedInterfaceOrientations~ipad": [
            "UIInterfaceOrientationPortrait",
            "UIInterfaceOrientationPortraitUpsideDown",
            "UIInterfaceOrientationLandscapeLeft",
            "UIInterfaceOrientationLandscapeRight",
        ],
        "UIRequiredDeviceCapabilities": ["arm64"],
    }
    for key, value in defaults.items():
        plist_data.setdefault(key, value)
    # Always enforce current build identity & version metadata.
    # Keep CFBundleDisplayName / CFBundleIdentifier / CFBundleExecutable constant across
    # versions so iOS + Sideloadly perform clean in-place updates using 1 single App ID.
    plist_data["CFBundleDisplayName"] = FIXED_DISPLAY_NAME
    plist_data["CFBundleIdentifier"] = "$(PRODUCT_BUNDLE_IDENTIFIER)"
    plist_data["CFBundleShortVersionString"] = f"{version}.0"
    plist_data["CFBundleVersion"] = version

    out_plist.parent.mkdir(parents=True, exist_ok=True)
    with out_plist.open("wb") as f:
        plistlib.dump(plist_data, f, fmt=plistlib.FMT_XML, sort_keys=True)


def write_bundle_module_shim(out_swift: Path) -> None:
    out_swift.write_text(
        "// Auto-generated ephemeral shim for standalone Xcode .ipa builds.\n"
        "import Foundation\n\n"
        "extension Bundle {\n"
        "    static let module: Bundle = .main\n"
        "}\n",
        encoding="utf-8",
    )


def generate_xcodeproj(
    swiftpm_dir: Path,
    work_dir: Path,
    app_name: str,
    version: str,
    bundle_id: str,
    configuration: str,
) -> Path:
    sources_dir = swiftpm_dir / "Sources"
    if not sources_dir.is_dir():
        raise SystemExit(f"Missing Sources directory: {sources_dir}")
    swift_files = sorted(p.resolve() for p in sources_dir.rglob("*.swift"))
    if not swift_files:
        raise SystemExit(f"No .swift files found in {sources_dir}")

    xcassets = (swiftpm_dir / "Resources" / "ToolIcons.xcassets").resolve()
    if not xcassets.is_dir():
        raise SystemExit(f"Missing asset catalog: {xcassets}")

    shim_swift = (work_dir / "BundleModuleShim.swift").resolve()
    write_bundle_module_shim(shim_swift)
    swift_files.append(shim_swift)

    info_plist = (work_dir / "Info.plist").resolve()
    build_merged_info_plist(swiftpm_dir, app_name, version, bundle_id, info_plist)

    proj_dir = (work_dir / f"{app_name}.xcodeproj").resolve()
    proj_dir.mkdir(parents=True, exist_ok=True)

    # Stable PBX object IDs
    project_id = pbx_id("PBXProject")
    main_group_id = pbx_id("PBXGroup:main")
    sources_group_id = pbx_id("PBXGroup:sources")
    resources_group_id = pbx_id("PBXGroup:resources")
    products_group_id = pbx_id("PBXGroup:products")
    product_ref_id = pbx_id("PBXFileReference:product")
    target_id = pbx_id("PBXNativeTarget:app")
    sources_phase_id = pbx_id("PBXSourcesBuildPhase")
    frameworks_phase_id = pbx_id("PBXFrameworksBuildPhase")
    resources_phase_id = pbx_id("PBXResourcesBuildPhase")
    proj_cfg_list_id = pbx_id("XCConfigurationList:project")
    target_cfg_list_id = pbx_id("XCConfigurationList:target")
    proj_debug_id = pbx_id("XCBuildConfiguration:project:Debug")
    proj_release_id = pbx_id("XCBuildConfiguration:project:Release")
    target_debug_id = pbx_id("XCBuildConfiguration:target:Debug")
    target_release_id = pbx_id("XCBuildConfiguration:target:Release")
    xcassets_ref_id = pbx_id("PBXFileReference:xcassets")
    xcassets_bf_id = pbx_id("PBXBuildFile:xcassets")
    info_plist_ref_id = pbx_id("PBXFileReference:infoplist")

    build_files_lines: list[str] = []
    file_refs_lines: list[str] = []
    source_group_children: list[str] = []
    source_phase_files: list[str] = []

    for sf in swift_files:
        ref_id = pbx_id(f"PBXFileReference:swift:{sf}")
        bf_id = pbx_id(f"PBXBuildFile:swift:{sf}")
        name = sf.name
        escaped_path = str(sf).replace("\\", "\\\\").replace('"', '\\"')
        file_refs_lines.append(
            f'\t\t{ref_id} /* {name} */ = {{isa = PBXFileReference; '
            f'lastKnownFileType = sourcecode.swift; name = "{name}"; '
            f'path = "{escaped_path}"; sourceTree = "<absolute>"; }};'
        )
        build_files_lines.append(
            f"\t\t{bf_id} /* {name} in Sources */ = {{isa = PBXBuildFile; fileRef = {ref_id} /* {name} */; }};"
        )
        source_group_children.append(f"\t\t\t\t{ref_id} /* {name} */,")
        source_phase_files.append(f"\t\t\t\t{bf_id} /* {name} in Sources */,")

    escaped_assets = str(xcassets).replace("\\", "\\\\").replace('"', '\\"')
    escaped_plist = str(info_plist).replace("\\", "\\\\").replace('"', '\\"')

    file_refs_lines.extend([
        f'\t\t{xcassets_ref_id} /* ToolIcons.xcassets */ = {{isa = PBXFileReference; '
        f'lastKnownFileType = folder.assetcatalog; name = ToolIcons.xcassets; '
        f'path = "{escaped_assets}"; sourceTree = "<absolute>"; }};',
        f'\t\t{info_plist_ref_id} /* Info.plist */ = {{isa = PBXFileReference; '
        f'lastKnownFileType = text.plist.xml; name = Info.plist; '
        f'path = "{escaped_plist}"; sourceTree = "<absolute>"; }};',
        f'\t\t{product_ref_id} /* {app_name}.app */ = {{isa = PBXFileReference; '
        f'explicitFileType = wrapper.application; includeInIndex = 0; '
        f'path = "{app_name}.app"; sourceTree = BUILT_PRODUCTS_DIR; }};',
    ])
    build_files_lines.append(
        f"\t\t{xcassets_bf_id} /* ToolIcons.xcassets in Resources */ = "
        f"{{isa = PBXBuildFile; fileRef = {xcassets_ref_id} /* ToolIcons.xcassets */; }};"
    )

    def target_settings(is_release: bool) -> str:
        opt = "-O" if is_release else "-Onone"
        comp_mode = "wholemodule" if is_release else "singlefile"
        return "\n".join([
            f'\t\t\t\tASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;',
            f'\t\t\t\tASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = "";',
            f'\t\t\t\tCLANG_ENABLE_MODULES = YES;',
            f'\t\t\t\tCODE_SIGN_IDENTITY = "";',
            f'\t\t\t\tCODE_SIGN_STYLE = Manual;',
            f'\t\t\t\tCODE_SIGNING_ALLOWED = NO;',
            f'\t\t\t\tCODE_SIGNING_REQUIRED = NO;',
            f'\t\t\t\tCURRENT_PROJECT_VERSION = {version};',
            f'\t\t\t\tDEVELOPMENT_TEAM = "";',
            f'\t\t\t\tENABLE_BITCODE = NO;',
            f'\t\t\t\tGENERATE_INFOPLIST_FILE = NO;',
            f'\t\t\t\tINFOPLIST_FILE = "{escaped_plist}";',
            f'\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 17.0;',
            f'\t\t\t\tLD_RUNPATH_SEARCH_PATHS = ("$(inherited)", "@executable_path/Frameworks");',
            f'\t\t\t\tMARKETING_VERSION = "{version}.0";',
            f'\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = "{bundle_id}";',
            f'\t\t\t\tPRODUCT_NAME = "{app_name}";',
            f'\t\t\t\tSDKROOT = iphoneos;',
            f'\t\t\t\tSUPPORTED_PLATFORMS = "iphoneos";',
            f'\t\t\t\tSWIFT_COMPILATION_MODE = {comp_mode};',
            f'\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = "{opt}";',
            f'\t\t\t\tSWIFT_VERSION = 5.0;',
            f'\t\t\t\tTARGETED_DEVICE_FAMILY = "2";',
        ])

    pbxproj = f"""// !$*UTF8*$!
{{
\tarchiveVersion = 1;
\tclasses = {{
\t}};
\tobjectVersion = 56;
\tobjects = {{

/* Begin PBXBuildFile section */
{chr(10).join(build_files_lines)}
/* End PBXBuildFile section */

/* Begin PBXFileReference section */
{chr(10).join(file_refs_lines)}
/* End PBXFileReference section */

/* Begin PBXFrameworksBuildPhase section */
\t\t{frameworks_phase_id} /* Frameworks */ = {{
\t\t\tisa = PBXFrameworksBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
\t\t{main_group_id} = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{sources_group_id} /* Sources */,
\t\t\t\t{resources_group_id} /* Resources */,
\t\t\t\t{products_group_id} /* Products */,
\t\t\t);
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{sources_group_id} /* Sources */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
{chr(10).join(source_group_children)}
\t\t\t);
\t\t\tname = Sources;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{resources_group_id} /* Resources */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{xcassets_ref_id} /* ToolIcons.xcassets */,
\t\t\t\t{info_plist_ref_id} /* Info.plist */,
\t\t\t);
\t\t\tname = Resources;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{products_group_id} /* Products */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{product_ref_id} /* {app_name}.app */,
\t\t\t);
\t\t\tname = Products;
\t\t\tsourceTree = "<group>";
\t\t}};
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
\t\t{target_id} /* {app_name} */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {target_cfg_list_id} /* Build configuration list for PBXNativeTarget "{app_name}" */;
\t\t\tbuildPhases = (
\t\t\t\t{sources_phase_id} /* Sources */,
\t\t\t\t{frameworks_phase_id} /* Frameworks */,
\t\t\t\t{resources_phase_id} /* Resources */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t);
\t\t\tname = "{app_name}";
\t\t\tproductName = "{app_name}";
\t\t\tproductReference = {product_ref_id} /* {app_name}.app */;
\t\t\tproductType = "com.apple.product-type.application";
\t\t}};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
\t\t{project_id} /* Project object */ = {{
\t\t\tisa = PBXProject;
\t\t\tattributes = {{
\t\t\t\tBuildIndependentTargetsInParallel = 1;
\t\t\t\tLastSwiftUpdateCheck = 1600;
\t\t\t\tLastUpgradeCheck = 1600;
\t\t\t}};
\t\t\tbuildConfigurationList = {proj_cfg_list_id} /* Build configuration list for PBXProject "{app_name}" */;
\t\t\tcompatibilityVersion = "Xcode 14.0";
\t\t\tdevelopmentRegion = de;
\t\t\thasScannedForEncodings = 0;
\t\t\tknownRegions = (
\t\t\t\tde,
\t\t\t\ten,
\t\t\t\tBase,
\t\t\t);
\t\t\tmainGroup = {main_group_id};
\t\t\tproductRefGroup = {products_group_id} /* Products */;
\t\t\tprojectDirPath = "";
\t\t\tprojectRoot = "";
\t\t\ttargets = (
\t\t\t\t{target_id} /* {app_name} */,
\t\t\t);
\t\t}};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
\t\t{resources_phase_id} /* Resources */ = {{
\t\t\tisa = PBXResourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t\t{xcassets_bf_id} /* ToolIcons.xcassets in Resources */,
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
\t\t{sources_phase_id} /* Sources */ = {{
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{chr(10).join(source_phase_files)}
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXSourcesBuildPhase section */

/* Begin XCBuildConfiguration section */
\t\t{proj_debug_id} /* Debug */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
\t\t\t\tALWAYS_SEARCH_USER_PATHS = NO;
\t\t\t\tCLANG_ENABLE_OBJC_ARC = YES;
\t\t\t\tDEBUG_INFORMATION_FORMAT = dwarf;
\t\t\t\tENABLE_STRICT_OBJC_MSGSEND = YES;
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 17.0;
\t\t\t\tMTL_ENABLE_DEBUG_INFO = NO;
\t\t\t\tONLY_ACTIVE_ARCH = NO;
\t\t\t\tSDKROOT = iphoneos;
\t\t\t}};
\t\t\tname = Debug;
\t\t}};
\t\t{proj_release_id} /* Release */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
\t\t\t\tALWAYS_SEARCH_USER_PATHS = NO;
\t\t\t\tCLANG_ENABLE_OBJC_ARC = YES;
\t\t\t\tDEBUG_INFORMATION_FORMAT = "dwarf-with-dsym";
\t\t\t\tENABLE_NS_ASSERTIONS = NO;
\t\t\t\tENABLE_STRICT_OBJC_MSGSEND = YES;
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 17.0;
\t\t\t\tMTL_ENABLE_DEBUG_INFO = NO;
\t\t\t\tONLY_ACTIVE_ARCH = NO;
\t\t\t\tSDKROOT = iphoneos;
\t\t\t\tVALIDATE_PRODUCT = YES;
\t\t\t}};
\t\t\tname = Release;
\t\t}};
\t\t{target_debug_id} /* Debug */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
{target_settings(False)}
\t\t\t}};
\t\t\tname = Debug;
\t\t}};
\t\t{target_release_id} /* Release */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
{target_settings(True)}
\t\t\t}};
\t\t\tname = Release;
\t\t}};
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
\t\t{proj_cfg_list_id} /* Build configuration list for PBXProject "{app_name}" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{proj_debug_id} /* Debug */,
\t\t\t\t{proj_release_id} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = {configuration};
\t\t}};
\t\t{target_cfg_list_id} /* Build configuration list for PBXNativeTarget "{app_name}" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{target_debug_id} /* Debug */,
\t\t\t\t{target_release_id} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = {configuration};
\t\t}};
/* End XCConfigurationList section */
\t}};
\trootObject = {project_id} /* Project object */;
}}
"""
    (proj_dir / "project.pbxproj").write_text(pbxproj, encoding="utf-8")

    schemes_dir = proj_dir / "xcshareddata" / "xcschemes"
    schemes_dir.mkdir(parents=True, exist_ok=True)
    scheme_xml = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion = "1600" version = "1.7">
   <BuildAction parallelizeBuildables = "YES" buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting = "NO" buildForRunning = "YES" buildForProfiling = "YES" buildForArchiving = "YES" buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{target_id}"
               BuildableName = "{app_name}.app"
               BlueprintName = "{app_name}"
               ReferencedContainer = "container:{app_name}.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <ArchiveAction buildConfiguration = "{configuration}" revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
"""
    (schemes_dir / f"{app_name}.xcscheme").write_text(scheme_xml, encoding="utf-8")
    return proj_dir


def package_ipa(app_path: Path, ipa_path: Path, expected_bundle_id: str) -> None:
    if not app_path.is_dir():
        raise SystemExit(f"Built .app bundle not found: {app_path}")
    app_name = app_path.stem
    binary = app_path / app_name
    assets_car = app_path / "Assets.car"
    info_plist = app_path / "Info.plist"
    for required in (binary, assets_car, info_plist):
        if not required.is_file():
            raise SystemExit(f"Verification failed: missing {required} inside {app_path}")

    # Verify Info.plist, arm64 slice, and strictly 1 App ID (0 embedded extensions).
    with info_plist.open("rb") as f:
        built_plist = plistlib.load(f)
    built_bundle_id = built_plist.get("CFBundleIdentifier")
    if built_bundle_id != expected_bundle_id:
        raise SystemExit(
            f"Verification failed: CFBundleIdentifier={built_bundle_id!r}, expected {expected_bundle_id!r}"
        )
    forbidden_dirs = [d for d in ("PlugIns", "Watch", "Extensions") if (app_path / d).exists()]
    appex_bundles = list(app_path.rglob("*.appex"))
    if forbidden_dirs or appex_bundles:
        raise SystemExit(
            f"Verification failed: embedded app extensions consume extra Free Apple ID App ID slots: "
            f"dirs={forbidden_dirs}, appex={appex_bundles}"
        )
    print(
        f"Sideloadly App-ID check OK: CFBundleIdentifier={built_bundle_id} "
        f"(1 permanent App ID reused across all versions, 0 extensions)"
    )

    if shutil.which("plutil"):
        subprocess.run(["plutil", "-lint", str(info_plist)], check=True)
    if shutil.which("file"):
        out = subprocess.check_output(["file", str(binary)], text=True)
        print(f"Binary info: {out.strip()}")
        if "arm64" not in out:
            raise SystemExit(f"Expected arm64 iOS binary, got: {out}")

    ipa_path.parent.mkdir(parents=True, exist_ok=True)
    if ipa_path.exists():
        ipa_path.unlink()

    # Package as standard Sideloadly-compatible Payload/<AppName>.app zip
    staging = app_path.parent / "_ipa_staging"
    if staging.exists():
        shutil.rmtree(staging)
    payload_app = staging / "Payload" / app_path.name
    payload_app.parent.mkdir(parents=True, exist_ok=True)
    shutil.copytree(app_path, payload_app, symlinks=True)

    if shutil.which("zip"):
        subprocess.run(
            ["zip", "-qry", str(ipa_path.resolve()), "Payload"],
            cwd=staging,
            check=True,
        )
    else:
        with zipfile.ZipFile(ipa_path, "w", compression=zipfile.ZIP_DEFLATED) as zf:
            for root_dir, _, files in os.walk(staging / "Payload"):
                for filename in files:
                    full = Path(root_dir) / filename
                    zf.write(full, full.relative_to(staging))
    shutil.rmtree(staging, ignore_errors=True)
    size_mb = ipa_path.stat().st_size / (1024 * 1024)
    print(f"Created Sideloadly IPA: {ipa_path} ({size_mb:.2f} MB)")


def main() -> int:
    parser = argparse.ArgumentParser(description="Build unsigned Sideloadly .ipa from GoodNotesBetaV<N>.swiftpm")
    parser.add_argument("--version", default=None, help="Version number (defaults to repo VERSION file)")
    parser.add_argument("--bundle-id", default=FIXED_BUNDLE_ID, help="Fixed CFBundleIdentifier across versions")
    parser.add_argument("--allow-custom-bundle-id", action="store_true", help="Allow overriding the fixed Bundle ID")
    parser.add_argument("--configuration", default="Release", choices=("Release", "Debug"))
    parser.add_argument("--work-dir", required=True, help="Temporary directory for ephemeral .xcodeproj & build products")
    parser.add_argument("--output", required=True, help="Output .ipa file path")
    parser.add_argument("--project-only", action="store_true", help="Only generate the ephemeral .xcodeproj (skip xcodebuild)")
    args = parser.parse_args()

    version = args.version or read_repo_version()
    if args.bundle_id != FIXED_BUNDLE_ID and not args.allow_custom_bundle_id:
        raise SystemExit(
            f"Refusing non-default bundle_id {args.bundle_id!r} without --allow-custom-bundle-id: "
            f"changing CFBundleIdentifier per version burns Free Apple ID App IDs (10/7-day limit)."
        )
    app_name = FIXED_APP_BUNDLE_NAME
    swiftpm_dir = ROOT / f"GoodNotesBetaV{version}.swiftpm"
    if not swiftpm_dir.is_dir():
        candidates = sorted(
            (p for p in ROOT.glob("GoodNotesBetaV*.swiftpm") if p.is_dir()),
            key=lambda p: int("".join(ch for ch in p.stem if ch.isdigit()) or "0"),
        )
        if candidates:
            swiftpm_dir = candidates[-1]
            print(f"Using active SwiftPM package: {swiftpm_dir.name} (for VERSION {version})")
        else:
            raise SystemExit(f"App package not found: {swiftpm_dir}")

    work_dir = Path(args.work_dir).resolve()
    work_dir.mkdir(parents=True, exist_ok=True)
    proj_dir = generate_xcodeproj(
        swiftpm_dir=swiftpm_dir,
        work_dir=work_dir,
        app_name=app_name,
        version=version,
        bundle_id=args.bundle_id,
        configuration=args.configuration,
    )
    print(f"Generated ephemeral Xcode project: {proj_dir}")
    if args.project_only:
        return 0

    derived_data = work_dir / "DerivedData"
    build_dir = work_dir / "BuildProducts"
    cmd = [
        "xcodebuild",
        "-project", str(proj_dir),
        "-scheme", app_name,
        "-configuration", args.configuration,
        "-sdk", "iphoneos",
        "-destination", "generic/platform=iOS",
        "-derivedDataPath", str(derived_data),
        f"CONFIGURATION_BUILD_DIR={build_dir}",
        "CODE_SIGNING_ALLOWED=NO",
        "CODE_SIGNING_REQUIRED=NO",
        "CODE_SIGN_IDENTITY=",
        "CODE_SIGNING_ENTITLEMENTS=",
        "build",
    ]
    print("Running:", " ".join(cmd))
    # V242: Bei einem Xcode-Fehler die echten Compiler-Zeilen zusätzlich als
    # GitHub-Actions-Annotationen ausgeben — so ist die Ursache direkt im
    # Run-/Annotations-Fenster sichtbar, ohne das Log-Archiv herunterladen
    # zu müssen (das auf macOS-Runnern oft nicht erreichbar ist).
    proc = subprocess.run(cmd, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    if proc.stdout:
        print(proc.stdout, end="" if proc.stdout.endswith("\n") else "\n", flush=True)
    if proc.returncode != 0:
        errors = [ln.strip() for ln in proc.stdout.splitlines()
                  if ": error:" in ln or ln.lstrip().startswith("error:")]
        for line in errors[:20]:
            safe = line.replace("%", "%25").replace("\r", " ").replace("\n", " ")
            print(f"::error::{safe}", flush=True)
        raise SystemExit(proc.returncode)

    app_path = build_dir / f"{app_name}.app"
    package_ipa(app_path, Path(args.output).resolve(), args.bundle_id)
    return 0


if __name__ == "__main__":
    sys.exit(main())
