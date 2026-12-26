#!/usr/bin/env python3
"""Generate the standalone MeteoraMusic.xcodeproj for this platform repo.

The project is deterministic and self-contained (no XcodeGen/Tuist needed).
Run after adding or removing source files:

    python3 Tools/generate_project.py
"""

from __future__ import annotations

import hashlib
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PROJECT_NAME = "MeteoraMusic"
BUNDLE_ID = "com.thomaswiebe.jellytune"
DEVELOPMENT_TEAM = "7K3SZYVUGU"

IOS_TARGET = "MeteoraMusic"
IOS_PRODUCT = "MeteoraMusic"
MAC_TARGET = "MeteoraMusicMac"
MAC_PRODUCT = "MeteoraMusicMac"

IOS_DIRS = ["App", "Models", "Net", "Player", "Shared", "Views"]
MAC_DIRS = ["Mac", "Models", "Net", "Player", "Shared"]
IOS_DEPLOYMENT_TARGET = "17.0"
MAC_DEPLOYMENT_TARGET = "26.0"


def oid(*parts: str) -> str:
    """Stable 24-character object id (always starts with a letter)."""
    return "A" + hashlib.md5("::".join(parts).encode()).hexdigest()[:23].upper()


# --------------------------------------------------------------------------- #
# File / group model
# --------------------------------------------------------------------------- #


class Project:
    def __init__(self) -> None:
        self.file_refs: dict[str, str] = {}
        self.file_ref_lines: list[str] = []
        self.build_files: list[str] = []
        self.groups: list[str] = []
        self.target_sources: dict[str, list[str]] = {"ios": [], "mac": []}
        self.target_resources: list[tuple[str, str]] = []

    def add_ref(self, key: str, path: str, file_type: str, name: str | None = None) -> str:
        if key in self.file_refs:
            return self.file_refs[key]
        ref = oid("ref", key)
        self.file_refs[key] = ref
        display = name or path
        self.file_ref_lines.append(
            f"\t\t{ref} /* {display} */ = {{isa = PBXFileReference; "
            f"lastKnownFileType = {file_type}; path = {path}; sourceTree = \"<group>\"; }};"
        )
        return ref

    def add_swift(self, rel_path: str, target: str) -> None:
        ref = self.add_ref(f"file:{rel_path}", Path(rel_path).name, "sourcecode.swift")
        build = oid("build", target, rel_path)
        self.build_files.append(
            f"\t\t{build} /* {Path(rel_path).name} in Sources */ = "
            f"{{isa = PBXBuildFile; fileRef = {ref} /* {Path(rel_path).name} */; }};"
        )
        self.target_sources[target].append(build)

    def add_resource(
        self,
        key: str,
        ref_path: str,
        label: str,
        file_type: str,
        target: str,
    ) -> None:
        ref = self.add_ref(f"res:{key}", ref_path, file_type)
        build = oid("build", target, key)
        self.build_files.append(
            f"\t\t{build} /* {label} in Resources */ = "
            f"{{isa = PBXBuildFile; fileRef = {ref} /* {label} */; }};"
        )
        self.target_resources.append((target, build))

    def add_group(
        self,
        key: str,
        children: list[str],
        path: str | None = None,
        name: str | None = None,
    ) -> str:
        gid = oid("group", key)
        attrs = []
        if name:
            attrs.append(f"name = {name}")
        if path:
            attrs.append(f"path = {path}")
        attrs.append('sourceTree = "<group>"')
        child_lines = ",\n".join(f"\t\t\t\t{c}" for c in children)
        body = f"\n{child_lines}\n\t\t\t" if children else ""
        self.groups.append(
            f"\t\t{gid} /* {name or path or key} */ = {{\n\t\t\tisa = PBXGroup;\n"
            f"\t\t\tchildren = ({body});\n\t\t\t" + ";\n\t\t\t".join(attrs) + ";\n\t\t};"
        )
        return gid


def all_swift_files(base: Path) -> dict[str, str]:
    """Map relative path -> filename for every Swift file under base."""
    result: dict[str, str] = {}
    if not base.is_dir():
        return result
    for path in sorted(base.rglob("*.swift")):
        result[path.relative_to(ROOT).as_posix()] = path.name
    return result


def build_source_tree(project: Project, base: Path, key: str = "") -> str | None:
    """Emit a PBXGroup tree for one directory, adding Swift refs."""
    if not base.is_dir():
        return None
    entries = sorted(base.iterdir(), key=lambda p: p.name)
    children: list[str] = []
    for entry in entries:
        if entry.is_dir():
            child = build_source_tree(project, entry, f"{key}/{entry.name}")
            if child:
                children.append(child)
        elif entry.suffix == ".swift":
            rel = entry.relative_to(ROOT).as_posix()
            ref = project.add_ref(f"file:{rel}", entry.name, "sourcecode.swift")
            children.append(ref)
    if not children:
        return None
    return project.add_group(f"group:{key}", children, path=base.name)


# --------------------------------------------------------------------------- #
# Build settings
# --------------------------------------------------------------------------- #

PROJECT_DEBUG = {
    "ALWAYS_SEARCH_USER_PATHS": "NO",
    "CLANG_ANALYZER_NONNULL": "YES",
    "CLANG_ENABLE_MODULES": "YES",
    "CLANG_ENABLE_OBJC_ARC": "YES",
    "CLANG_WARN_DOCUMENTATION_COMMENTS": "YES",
    "COPY_PHASE_STRIP": "NO",
    "DEBUG_INFORMATION_FORMAT": "dwarf",
    "ENABLE_STRICT_OBJC_MSGSEND": "YES",
    "ENABLE_TESTABILITY": "YES",
    "GCC_C_LANGUAGE_STANDARD": "gnu17",
    "GCC_DYNAMIC_NO_PIC": "NO",
    "GCC_NO_COMMON_BLOCKS": "YES",
    "GCC_OPTIMIZATION_LEVEL": "0",
    "GCC_PREPROCESSOR_DEFINITIONS": '("DEBUG=1", "$(inherited)")',
    "MTL_ENABLE_DEBUG_INFO": "INCLUDE_SOURCE",
    "MTL_FAST_MATH": "YES",
    "ONLY_ACTIVE_ARCH": "YES",
    "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG",
    "SWIFT_OPTIMIZATION_LEVEL": '"-Onone"',
    "SWIFT_VERSION": "5.0",
}

PROJECT_RELEASE = {
    "ALWAYS_SEARCH_USER_PATHS": "NO",
    "CLANG_ANALYZER_NONNULL": "YES",
    "CLANG_ENABLE_MODULES": "YES",
    "CLANG_ENABLE_OBJC_ARC": "YES",
    "CLANG_WARN_DOCUMENTATION_COMMENTS": "YES",
    "COPY_PHASE_STRIP": "NO",
    "DEBUG_INFORMATION_FORMAT": '"dwarf-with-dsym"',
    "ENABLE_NS_ASSERTIONS": "NO",
    "ENABLE_STRICT_OBJC_MSGSEND": "YES",
    "GCC_C_LANGUAGE_STANDARD": "gnu17",
    "GCC_NO_COMMON_BLOCKS": "YES",
    "MTL_ENABLE_DEBUG_INFO": "NO",
    "MTL_FAST_MATH": "YES",
    "SWIFT_COMPILATION_MODE": "wholemodule",
    "SWIFT_OPTIMIZATION_LEVEL": '"-O"',
    "SWIFT_VERSION": "5.0",
    "VALIDATE_PRODUCT": "YES",
}

IOS_SETTINGS = {
    "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
    "CODE_SIGN_STYLE": "Automatic",
    "CURRENT_PROJECT_VERSION": "8",
    "DEVELOPMENT_TEAM": DEVELOPMENT_TEAM,
    "ENABLE_PREVIEWS": "YES",
    "GENERATE_INFOPLIST_FILE": "NO",
    "INFOPLIST_FILE": "ios/Resources/Info.plist",
    "IPHONEOS_DEPLOYMENT_TARGET": IOS_DEPLOYMENT_TARGET,
    "LD_RUNPATH_SEARCH_PATHS": '("$(inherited)", "@executable_path/Frameworks")',
    "MARKETING_VERSION": "1.6.1",
    "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_ID,
    "PRODUCT_NAME": '"$(TARGET_NAME)"',
    "SDKROOT": "iphoneos",
    "SUPPORTED_PLATFORMS": '"iphoneos iphonesimulator"',
    "SWIFT_EMIT_LOC_STRINGS": "YES",
    "SWIFT_VERSION": "5.0",
    "TARGETED_DEVICE_FAMILY": "1",
}

MAC_SETTINGS = {
    "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
    "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
    "CODE_SIGN_STYLE": "Automatic",
    "COMBINE_HIDPI_IMAGES": "YES",
    "CURRENT_PROJECT_VERSION": "8",
    "DEVELOPMENT_TEAM": DEVELOPMENT_TEAM,
    "ENABLE_HARDENED_RUNTIME": "YES",
    "ENABLE_PREVIEWS": "YES",
    "GENERATE_INFOPLIST_FILE": "NO",
    "INFOPLIST_FILE": "macos/Resources/MacInfo.plist",
    "LD_RUNPATH_SEARCH_PATHS": '("$(inherited)", "@executable_path/../Frameworks")',
    "MACOSX_DEPLOYMENT_TARGET": MAC_DEPLOYMENT_TARGET,
    "MARKETING_VERSION": "1.6.1",
    "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_ID,
    "PRODUCT_NAME": MAC_PRODUCT,
    "SDKROOT": "macosx",
    "SUPPORTED_PLATFORMS": "macosx",
    "SWIFT_EMIT_LOC_STRINGS": "YES",
    "SWIFT_VERSION": "5.0",
}



def settings_block(settings: dict, indent: str = "\t\t\t\t") -> str:
    return "\n".join(f"{indent}{key} = {value};" for key, value in sorted(settings.items()))


def build_config(key: str, name: str, settings: dict) -> str:
    return (
        f"\t\t{oid('config', key)} /* {name} */ = {{\n"
        f"\t\t\tisa = XCBuildConfiguration;\n"
        f"\t\t\tbuildSettings = {{\n{settings_block(settings)}\n\t\t\t}};\n"
        f"\t\t\tname = {name};\n\t\t}};"
    )


SCHEME = """<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion = "2700" version = "1.7">
   <BuildAction parallelizeBuildables = "YES" buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting = "YES" buildForRunning = "YES" buildForProfiling = "YES" buildForArchiving = "YES" buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{target_id}"
               BuildableName = "{product}.app"
               BlueprintName = "{target_name}"
               ReferencedContainer = "container:{project_name}.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv = "YES">
      <Testables>
      </Testables>
   </TestAction>
   <LaunchAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle = "0" useCustomWorkingDirectory = "NO" ignoresPersistentStateOnLaunch = "NO" debugDocumentVersioning = "YES" debugServiceExtension = "internal" allowLocationSimulation = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{target_id}"
            BuildableName = "{product}.app"
            BlueprintName = "{target_name}"
            ReferencedContainer = "container:{project_name}.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction buildConfiguration = "Release" shouldUseLaunchSchemeArgsEnv = "YES" savedToolIdentifier = "" useCustomWorkingDirectory = "NO" debugDocumentVersioning = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{target_id}"
            BuildableName = "{product}.app"
            BlueprintName = "{target_name}"
            ReferencedContainer = "container:{project_name}.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction buildConfiguration = "Release" revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
"""



# --------------------------------------------------------------------------- #
# Main — standalone single-platform projects
# --------------------------------------------------------------------------- #

def _pick_platform() -> str:
    import argparse

    parser = argparse.ArgumentParser(description="Generate the standalone Meteora Music Xcode project")
    parser.add_argument("--platform", choices=["ios", "macos"], default=None)
    args = parser.parse_args()
    if args.platform:
        return "ios" if args.platform == "ios" else "mac"
    has_ios = (ROOT / "ios" / "Sources").is_dir()
    has_mac = (ROOT / "macos" / "Sources").is_dir()
    if has_ios and not has_mac:
        return "ios"
    if has_mac and not has_ios:
        return "mac"
    parser.error("pass --platform ios|macos (or run inside a single-platform checkout)")


def main() -> int:
    target = _pick_platform()
    if target == "ios":
        platform_dir = "ios"
        target_name = IOS_TARGET
        product = IOS_PRODUCT
        settings = IOS_SETTINGS
        dirs = IOS_DIRS
        assets_name = "Assets.xcassets"
        info_name = "Info.plist"
    else:
        platform_dir = "macos"
        target_name = MAC_TARGET
        product = MAC_PRODUCT
        settings = MAC_SETTINGS
        dirs = MAC_DIRS
        assets_name = "MacAssets.xcassets"
        info_name = "MacInfo.plist"

    base = ROOT / platform_dir / "Sources"
    if not base.is_dir():
        print(f"missing {base}", file=__import__("sys").stderr)
        return 1

    project = Project()
    source_group = build_source_tree(project, base, f"{target}/Sources")
    if not source_group:
        print(f"no Swift sources found under {base}", file=__import__("sys").stderr)
        return 1
    for dirname in dirs:
        for rel_path in all_swift_files(base / dirname):
            project.add_swift(rel_path, target)

    # Product
    product_ref_id = oid("ref", f"product:{target}")
    project.file_refs[f"product:{target}"] = product_ref_id
    project.file_ref_lines.append(
        f"\t\t{product_ref_id} /* {product}.app */ = {{isa = PBXFileReference; "
        f"explicitFileType = wrapper.application; includeInIndex = 0; "
        f"path = {product}.app; sourceTree = BUILT_PRODUCTS_DIR; }};"
    )

    # Resources
    assets_path = f"{platform_dir}/Resources/{assets_name}"
    assets_ref = project.add_ref(f"res:{assets_path}", assets_name, "folder.assetcatalog")
    project.add_resource(assets_path, assets_name, assets_name, "folder.assetcatalog", target)
    info_path = f"{platform_dir}/Resources/{info_name}"
    info_ref = project.add_ref(f"res:{info_path}", info_name, "text.plist.xml")
    startup_sound_path = f"{platform_dir}/Resources/meteora-startup.wav"
    startup_sound_ref = project.add_ref(
        f"res:{startup_sound_path}", "meteora-startup.wav", "audio.wav"
    )
    project.add_resource(
        startup_sound_path, "meteora-startup.wav", "meteora-startup.wav", "audio.wav", target
    )
    resources_group = project.add_group(
        f"group:{platform_dir}/Resources", [assets_ref, info_ref, startup_sound_ref], path="Resources"
    )
    platform_group = project.add_group(
        f"group:{platform_dir}", [source_group, resources_group], path=platform_dir
    )

    products_group = oid("group", "group:Products")
    project.groups.append(
        f"\t\t{products_group} /* Products */ = {{isa = PBXGroup; children = (\n"
        f"\t\t\t\t{product_ref_id} /* {product}.app */,\n"
        f"\t\t\t); name = Products; sourceTree = \"<group>\"; }};"
    )
    root_group = oid("group", "group:root")
    project.groups.append(
        f"\t\t{root_group} = {{isa = PBXGroup; children = (\n"
        f"\t\t\t\t{platform_group} /* {platform_dir} */,\n"
        f"\t\t\t\t{products_group} /* Products */,\n"
        f"\t\t\t); sourceTree = \"<group>\"; }};"
    )

    project_phase_id = oid("project")
    objects: list[str] = []
    objects.append(
        "/* Begin PBXBuildFile section */\n"
        + "\n".join(sorted(project.build_files))
        + "\n/* End PBXBuildFile section */"
    )
    objects.append(
        "/* Begin PBXFileReference section */\n"
        + "\n".join(sorted(project.file_ref_lines))
        + "\n/* End PBXFileReference section */"
    )
    objects.append(
        "/* Begin PBXFrameworksBuildPhase section */\n"
        + f"\t\t{oid('phase', target, 'frameworks')} /* Frameworks */ = {{\n"
        + "\t\t\tisa = PBXFrameworksBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n"
        + "\t\t\tfiles = (\n\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t};"
        + "\n/* End PBXFrameworksBuildPhase section */"
    )
    objects.append(
        "/* Begin PBXGroup section */\n"
        + "\n".join(sorted(project.groups))
        + "\n/* End PBXGroup section */"
    )

    sources = "".join(
        f"\n\t\t\t\t{b} /* in Sources */," for b in project.target_sources[target]
    )
    objects.append(
        "/* Begin PBXSourcesBuildPhase section */\n"
        + f"\t\t{oid('phase', target, 'sources')} /* Sources */ = {{\n"
        + "\t\t\tisa = PBXSourcesBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n"
        + f"\t\t\tfiles = ({sources}\n\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t}};"
        + "\n/* End PBXSourcesBuildPhase section */"
    )
    resources = "".join(
        f"\n\t\t\t\t{b} /* in Resources */,"
        for t, b in project.target_resources if t == target
    )
    objects.append(
        "/* Begin PBXResourcesBuildPhase section */\n"
        + f"\t\t{oid('phase', target, 'resources')} /* Resources */ = {{\n"
        + "\t\t\tisa = PBXResourcesBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n"
        + f"\t\t\tfiles = ({resources}\n\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t}};"
        + "\n/* End PBXResourcesBuildPhase section */"
    )

    target_id = oid("target", target)
    objects.append(
        "/* Begin PBXNativeTarget section */\n"
        + f"\t\t{target_id} /* {target_name} */ = {{\n"
        + "\t\t\tisa = PBXNativeTarget;\n"
        + f"\t\t\tbuildConfigurationList = {oid('configlist', target)};\n"
        + "\t\t\tbuildPhases = (\n"
        + f"\t\t\t\t{oid('phase', target, 'sources')} /* Sources */,\n"
        + f"\t\t\t\t{oid('phase', target, 'frameworks')} /* Frameworks */,\n"
        + f"\t\t\t\t{oid('phase', target, 'resources')} /* Resources */,\n"
        + "\t\t\t);\n\t\t\tbuildRules = (\n\t\t\t);\n\t\t\tdependencies = (\n\t\t\t);\n"
        + f"\t\t\tname = {target_name};\n\t\t\tproductName = {target_name};\n"
        + f"\t\t\tproductReference = {product_ref_id} /* {product}.app */;\n"
        + "\t\t\tproductType = \"com.apple.product-type.application\";\n\t\t};"
        + "\n/* End PBXNativeTarget section */"
    )

    objects.append(
        "/* Begin PBXProject section */\n"
        + f"\t\t{project_phase_id} /* Project object */ = {{\n\t\t\tisa = PBXProject;\n"
        + "\t\t\tattributes = {\n\t\t\t\tBuildIndependentTargetsInParallel = 1;\n"
        + "\t\t\t\tLastSwiftUpdateCheck = 2700;\n\t\t\t\tLastUpgradeCheck = 2700;\n"
        + "\t\t\t\tTargetAttributes = {\n"
        + f"\t\t\t\t\t{target_id} = {{ CreatedOnToolsVersion = 27.0; }};\n"
        + "\t\t\t\t};\n\t\t\t};\n"
        + f"\t\t\tbuildConfigurationList = {oid('configlist', 'project')};\n"
        + "\t\t\tcompatibilityVersion = \"Xcode 14.0\";\n\t\t\tdevelopmentRegion = en;\n"
        + "\t\t\thasScannedForEncodings = 0;\n\t\t\tknownRegions = (\n\t\t\t\ten,\n\t\t\t\tBase,\n\t\t\t);\n"
        + f"\t\t\tmainGroup = {root_group};\n\t\t\tproductRefGroup = {products_group};\n"
        + "\t\t\tprojectDirPath = \"\";\n\t\t\tprojectRoot = \"\";\n"
        + "\t\t\ttargets = (\n"
        + f"\t\t\t\t{target_id} /* {target_name} */,\n"
        + "\t\t\t);\n\t\t};\n"
        + "/* End PBXProject section */"
    )

    objects.append(
        "/* Begin XCBuildConfiguration section */\n"
        + "\n".join([
            build_config("project-debug", "Debug", PROJECT_DEBUG),
            build_config("project-release", "Release", PROJECT_RELEASE),
            build_config(f"{target}-debug", "Debug", settings),
            build_config(f"{target}-release", "Release", settings),
        ])
        + "\n/* End XCBuildConfiguration section */"
    )
    config_lists = [
        f'\t\t{oid("configlist", "project")} /* Build configuration list for PBXProject "{PROJECT_NAME}" */ = {{\n'
        f"\t\t\tisa = XCConfigurationList;\n\t\t\tbuildConfigurations = (\n"
        f"\t\t\t\t{oid('config', 'project-debug')} /* Debug */,\n"
        f"\t\t\t\t{oid('config', 'project-release')} /* Release */,\n"
        f"\t\t\t);\n\t\t\tdefaultConfigurationIsVisible = 0;\n\t\t\tdefaultConfigurationName = Release;\n\t\t}};",
        f'\t\t{oid("configlist", target)} /* Build configuration list for PBXNativeTarget "{target_name}" */ = {{\n'
        f"\t\t\tisa = XCConfigurationList;\n\t\t\tbuildConfigurations = (\n"
        f"\t\t\t\t{oid('config', target + '-debug')} /* Debug */,\n"
        f"\t\t\t\t{oid('config', target + '-release')} /* Release */,\n"
        f"\t\t\t);\n\t\t\tdefaultConfigurationIsVisible = 0;\n\t\t\tdefaultConfigurationName = Release;\n\t\t}};",
    ]
    objects.append(
        "/* Begin XCConfigurationList section */\n"
        + "\n".join(config_lists)
        + "\n/* End XCConfigurationList section */"
    )

    pbxproj = (
        "// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {\n\t};\n"
        "\tobjectVersion = 56;\n\tobjects = {\n\n"
        + "\n\n".join(objects)
        + f"\n\n\t}};\n\trootObject = {project_phase_id} /* Project object */;\n}}\n"
    )

    project_dir = ROOT / f"{PROJECT_NAME}.xcodeproj"
    if project_dir.exists():
        shutil.rmtree(project_dir)
    project_dir.mkdir(parents=True)
    (project_dir / "project.pbxproj").write_text(pbxproj, encoding="utf-8")
    scheme_dir = project_dir / "xcshareddata" / "xcschemes"
    scheme_dir.mkdir(parents=True, exist_ok=True)
    (scheme_dir / f"{target_name}.xcscheme").write_text(
        SCHEME.format(
            target_id=target_id,
            product=product,
            target_name=target_name,
            project_name=PROJECT_NAME,
        ),
        encoding="utf-8",
    )
    print(
        f"wrote {project_dir / 'project.pbxproj'} "
        f"({len(project.target_sources[target])} {platform_dir} Swift files)"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
