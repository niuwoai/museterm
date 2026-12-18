export {
  checkPluginPackage,
  definePlugin,
  maximumCommandPriority,
  manifestSchemaVersion,
  pluginCommandID,
  pluginManifestSchema,
  pluginPermissions,
  versionRangeCovers,
} from "./manifest.js"

export type {
  AgentScreenKind,
  CheckPluginPackageOptions,
  LocalizedText,
  ManifestIssue,
  PluginAutoRespondProvider,
  PluginCommand,
  PluginKeyRemap,
  PluginKeyRemapCondition,
  PluginManifest,
  PluginPackage,
  PluginPermission,
  PluginPreference,
  PluginPreferenceChoice,
  PluginScreenProvider,
} from "./manifest.js"
