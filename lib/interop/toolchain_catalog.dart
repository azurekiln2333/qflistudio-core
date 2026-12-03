/// Identity-only catalog of the eleven cross-app toolchain products.
///
/// A catalog row is identity, not evidence of installation, capability support,
/// receiver routing, or runtime availability.
library;

import 'src/toolchain_products.g.dart';

/// Immutable cross-app product identity from the frozen catalog source.
final class ToolchainProduct {
  const ToolchainProduct({
    required this.id,
    required this.primaryLanguage,
    required this.androidExtensionId,
    required this.ohosBundleName,
  });

  /// Frozen repository slug, such as `qflistudio-cpp`.
  final String id;

  /// Frozen capability primary-language key.
  final String primaryLanguage;

  /// Frozen Android extension package identity.
  final String androidExtensionId;

  /// Frozen OpenHarmony receiver bundle identity.
  final String ohosBundleName;
}

/// Identity-only product rows. This API intentionally has no support flags,
/// Ability names, product labels, aliases, or accepted file suffixes.
abstract final class ToolchainProducts {
  static final List<ToolchainProduct> all = List<ToolchainProduct>.unmodifiable(
    toolchainProductRows.map(
      (row) => ToolchainProduct(
        id: row['id']!,
        primaryLanguage: row['primaryLanguage']!,
        androidExtensionId: row['androidExtensionId']!,
        ohosBundleName: row['ohosBundleName']!,
      ),
    ),
  );

  static final Map<String, ToolchainProduct> _byId = Map<String, ToolchainProduct>.unmodifiable(
    <String, ToolchainProduct>{for (final product in all) product.id: product},
  );
  static final Map<String, ToolchainProduct> _byAndroidExtensionId =
      Map<String, ToolchainProduct>.unmodifiable(
        <String, ToolchainProduct>{
          for (final product in all) product.androidExtensionId: product,
        },
      );
  static final Map<String, ToolchainProduct> _byReceiverBundle =
      Map<String, ToolchainProduct>.unmodifiable(
        <String, ToolchainProduct>{
          for (final product in all) product.ohosBundleName: product,
        },
      );

  static ToolchainProduct? byId(String id) => _byId[id];

  static ToolchainProduct? byAndroidExtensionId(String id) =>
      _byAndroidExtensionId[id];

  static ToolchainProduct? byReceiverBundle(String bundle) =>
      _byReceiverBundle[bundle];
}
