import 'package:flutter/foundation.dart';

enum AdminGrantType {
  lifetime('lifetime', 'Lifetime Premium'),
  ownerVip('owner_vip', 'Owner Lifetime VIP'),
  trial('trial', '30-Day Trial'),
  days('days', 'Custom Days');

  final String apiValue;
  final String label;

  const AdminGrantType(this.apiValue, this.label);
}

@immutable
class AdminStats {
  final int totalUsers;
  final int superAdmins;
  final int disabledUsers;
  final int activePaid;
  final int activeTrial;
  final int activeComped;
  final int activeOwnerVip;
  final int cancelledOrExpired;
  final DateTime? generatedAt;

  const AdminStats({
    required this.totalUsers,
    required this.superAdmins,
    required this.disabledUsers,
    required this.activePaid,
    required this.activeTrial,
    required this.activeComped,
    required this.activeOwnerVip,
    required this.cancelledOrExpired,
    this.generatedAt,
  });

  int get totalActivePremium => activePaid + activeTrial + activeComped + activeOwnerVip;

  factory AdminStats.fromJson(Map<String, dynamic> json) {
    return AdminStats(
      totalUsers: (json['totalUsers'] as num?)?.toInt() ?? 0,
      superAdmins: (json['superAdmins'] as num?)?.toInt() ?? 0,
      disabledUsers: (json['disabledUsers'] as num?)?.toInt() ?? 0,
      activePaid: (json['activePaid'] as num?)?.toInt() ?? 0,
      activeTrial: (json['activeTrial'] as num?)?.toInt() ?? 0,
      activeComped: (json['activeComped'] as num?)?.toInt() ?? 0,
      activeOwnerVip: (json['activeOwnerVip'] as num?)?.toInt() ?? 0,
      cancelledOrExpired: (json['cancelledOrExpired'] as num?)?.toInt() ?? 0,
      generatedAt: json['generatedAt'] is String
          ? DateTime.tryParse(json['generatedAt'] as String)
          : null,
    );
  }
}

@immutable
class AdminUserSubscription {
  final String status;
  final String tier;
  final String planCode;
  final String planName;
  final String interval;
  final DateTime? expiryDate;
  final bool isAutoRenewing;
  final String? reference;

  const AdminUserSubscription({
    required this.status,
    required this.tier,
    required this.planCode,
    required this.planName,
    required this.interval,
    this.expiryDate,
    required this.isAutoRenewing,
    this.reference,
  });

  bool get isPremiumActive {
    if (tier != 'premium') return false;
    if (status != 'active' && status != 'trial') return false;
    if (expiryDate != null && DateTime.now().isAfter(expiryDate!)) {
      return false;
    }
    return true;
  }

  bool get isOwnerVip => planCode == 'OWNER_LIFETIME_VIP' && isPremiumActive;

  factory AdminUserSubscription.fromJson(Map<String, dynamic> json) {
    return AdminUserSubscription(
      status: json['status'] as String? ?? 'none',
      tier: json['tier'] as String? ?? 'free',
      planCode: json['planCode'] as String? ?? '',
      planName: json['planName'] as String? ?? 'Free Tier',
      interval: json['interval'] as String? ?? 'none',
      expiryDate: json['expiryDate'] is String
          ? DateTime.tryParse(json['expiryDate'] as String)
          : null,
      isAutoRenewing: json['isAutoRenewing'] as bool? ?? false,
      reference: json['reference'] as String?,
    );
  }
}

@immutable
class AdminUserRecord {
  final String uid;
  final String? email;
  final String? displayName;
  final bool disabled;
  final bool isSuperAdmin;
  final List<String> providers;
  final String? createdAt;
  final String? lastSignInAt;
  final AdminUserSubscription? subscription;

  const AdminUserRecord({
    required this.uid,
    this.email,
    this.displayName,
    required this.disabled,
    required this.isSuperAdmin,
    required this.providers,
    this.createdAt,
    this.lastSignInAt,
    this.subscription,
  });

  String get displayLabel {
    if (displayName != null && displayName!.trim().isNotEmpty) {
      return displayName!.trim();
    }
    if (email != null && email!.trim().isNotEmpty) {
      return email!.trim();
    }
    return uid;
  }

  factory AdminUserRecord.fromJson(Map<String, dynamic> json) {
    final rawProviders = json['providers'];
    final providers = rawProviders is List
        ? rawProviders.whereType<String>().toList(growable: false)
        : const <String>[];
    final rawSub = json['subscription'];
    return AdminUserRecord(
      uid: json['uid'] as String? ?? '',
      email: json['email'] as String?,
      displayName: json['displayName'] as String?,
      disabled: json['disabled'] as bool? ?? false,
      isSuperAdmin: json['isSuperAdmin'] as bool? ?? false,
      providers: providers,
      createdAt: json['createdAt'] as String?,
      lastSignInAt: json['lastSignInAt'] as String?,
      subscription: rawSub is Map<String, dynamic>
          ? AdminUserSubscription.fromJson(rawSub)
          : null,
    );
  }

  AdminUserRecord copyWith({AdminUserSubscription? subscription}) {
    return AdminUserRecord(
      uid: uid,
      email: email,
      displayName: displayName,
      disabled: disabled,
      isSuperAdmin: isSuperAdmin,
      providers: providers,
      createdAt: createdAt,
      lastSignInAt: lastSignInAt,
      subscription: subscription ?? this.subscription,
    );
  }
}

@immutable
class AdminUsersPage {
  final List<AdminUserRecord> users;
  final String? nextPageToken;

  const AdminUsersPage({
    required this.users,
    this.nextPageToken,
  });
}

@immutable
class AdminAuditLogEntry {
  final String id;
  final String actorUid;
  final String? actorEmail;
  final String targetUid;
  final String? targetEmail;
  final String action;
  final String? reason;
  final String source;
  final DateTime? createdAt;
  final Map<String, dynamic> metadata;

  const AdminAuditLogEntry({
    required this.id,
    required this.actorUid,
    this.actorEmail,
    required this.targetUid,
    this.targetEmail,
    required this.action,
    this.reason,
    required this.source,
    this.createdAt,
    this.metadata = const {},
  });

  String get actorLabel {
    if (actorEmail != null && actorEmail!.trim().isNotEmpty) {
      return actorEmail!.trim();
    }
    return actorUid;
  }

  String get targetLabel {
    if (targetEmail != null && targetEmail!.trim().isNotEmpty) {
      return targetEmail!.trim();
    }
    return targetUid;
  }

  String get actionLabel {
    switch (action) {
      case 'grant_subscription':
        return 'Granted Subscription';
      case 'revoke_subscription':
        return 'Revoked Subscription';
      case 'grant_super_admin':
        return 'Granted Super Admin';
      case 'revoke_super_admin':
        return 'Revoked Super Admin';
      default:
        return action.replaceAll('_', ' ');
    }
  }
}

@immutable
class AdminAuditLogsPage {
  final List<AdminAuditLogEntry> logs;
  final Object? lastDocument;
  final bool hasMore;

  const AdminAuditLogsPage({
    required this.logs,
    this.lastDocument,
    required this.hasMore,
  });
}
