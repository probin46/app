import 'package:cloud_firestore/cloud_firestore.dart';
import 'premium_access.dart';

/// Stable feature identifiers shared by Android and Flutter Web.
enum LumaPremiumFeature {
  aiAssistant,
  voiceTranscription,
  messageTranslation,
  aiChatSummaries,
  smartReplies,
  aiWallpaperCreator,
  animatedProfiles,
  exclusiveThemes,
  profileAnalytics,
  lumaIdentity,
  exclusiveReactions,
  premiumStories,
  largerFileLimits,
  multipleAccounts,
  advancedPrivacy,
  lumaMemories,
  advancedSearch,
  prioritySupport,
}

class LumaPremiumLimits {
  const LumaPremiumLimits._();

  static const int freePinnedChats = 5;
  static const int premiumPinnedChats = 10;
  static const int freeChatFolders = 4;
  static const int premiumChatFolders = 20;

  static int pinnedChats({required bool premium}) =>
      premium ? premiumPinnedChats : freePinnedChats;

  static int chatFolders({required bool premium}) =>
      premium ? premiumChatFolders : freeChatFolders;
}

/// Central client-side feature gate. Server endpoints and Firestore rules must
/// independently enforce the same entitlement for privileged operations.
class LumaPremiumFeatureAccess {
  LumaPremiumFeatureAccess._();

  static Future<bool> isPremium(Map<String, dynamic>? userData) =>
      hasVerifiedPremiumForCurrentUser(userData);

  static Future<bool> canUse(
    LumaPremiumFeature feature,
    Map<String, dynamic>? userData,
  ) async {
    // All 18 roadmap features are subscription benefits. No mock account or
    // client-editable Firestore boolean is sufficient to unlock them.
    return isPremium(userData);
  }

  static Future<void> require(
    LumaPremiumFeature feature,
    Map<String, dynamic>? userData,
  ) async {
    if (!await canUse(feature, userData)) {
      throw PremiumFeatureLockedException(feature);
    }
  }
}

class PremiumFeatureLockedException implements Exception {
  final LumaPremiumFeature feature;
  const PremiumFeatureLockedException(this.feature);

  @override
  String toString() => 'Luma Premium is required for ${feature.name}.';
}
