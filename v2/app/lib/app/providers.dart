import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart' as launcher;

import '../core/data/admin.dart';
import '../core/data/agent.dart';
import '../core/data/demo_repository.dart';
import '../core/data/firebase/push_service.dart';
import '../core/data/repositories.dart';
import '../core/data/session.dart';
import '../core/data/sms_detection.dart';
import '../core/data/voice.dart';
import '../core/domain/account.dart';
import '../core/domain/agent_models.dart';
import '../core/domain/default_categories.dart';
import '../core/domain/home_insights.dart';
import '../core/domain/models.dart';
import '../core/domain/report.dart';
import '../core/domain/sms_categories.dart';
import '../core/domain/voice.dart';
import '../core/format/money.dart';

/// Current time. Overridden in tests; invalidated on pull-to-refresh/resume.
final nowProvider = Provider<DateTime>((ref) => DateTime.now());

/// Loaded in `main` before the app starts.
final sharedPreferencesProvider = Provider<SharedPreferences>(
  (ref) => throw UnimplementedError('sharedPreferencesProvider not overridden'),
);

class _BoolSetting extends Notifier<bool> {
  _BoolSetting(this.key);

  final String key;

  @override
  bool build() => ref.watch(sharedPreferencesProvider).getBool(key) ?? false;

  void set(bool value) {
    state = value;
    ref.read(sharedPreferencesProvider).setBool(key, value);
  }

  void toggle() => set(!state);
}

/// Privacy mode: mask every amount on screen.
final hideAmountsProvider =
    NotifierProvider<_BoolSetting, bool>(() => _BoolSetting('hideAmounts'));

final moneyProvider =
    Provider<Money>((ref) => Money(hidden: ref.watch(hideAmountsProvider)));

class ThemeModeSetting extends Notifier<ThemeMode> {
  static const _key = 'themeMode';

  @override
  ThemeMode build() {
    final name = ref.watch(sharedPreferencesProvider).getString(_key);
    return ThemeMode.values.where((m) => m.name == name).firstOrNull ??
        ThemeMode.system;
  }

  void set(ThemeMode mode) {
    state = mode;
    ref.read(sharedPreferencesProvider).setString(_key, mode.name);
  }
}

final themeModeProvider =
    NotifierProvider<ThemeModeSetting, ThemeMode>(ThemeModeSetting.new);

/// The assistant model key the user picked in Profile (D-027), sent with
/// every question. An unknown stored key falls back to the default.
class AgentModelSetting extends Notifier<String> {
  static const _key = 'agentModel';

  @override
  String build() =>
      agentModelOption(ref.watch(sharedPreferencesProvider).getString(_key)).key;

  void set(String key) {
    state = agentModelOption(key).key;
    ref.read(sharedPreferencesProvider).setString(_key, state);
  }
}

final agentModelProvider =
    NotifierProvider<AgentModelSetting, String>(AgentModelSetting.new);

/// The language the user talks to the assistant in (D-028), from Profile ›
/// Assistant › Voice language. An unknown stored key falls back to English.
class VoiceLanguageSetting extends Notifier<VoiceLanguage> {
  static const _key = 'voiceLanguage';

  @override
  VoiceLanguage build() =>
      voiceLanguageOf(ref.watch(sharedPreferencesProvider).getString(_key));

  void set(VoiceLanguage language) {
    state = language;
    ref.read(sharedPreferencesProvider).setString(_key, language.key);
  }
}

final voiceLanguageProvider =
    NotifierProvider<VoiceLanguageSetting, VoiceLanguage>(VoiceLanguageSetting.new);

/// Speech recognition and text-to-speech. Demo mode and tests use a scripted
/// fake; `backend.dart` swaps in the phone's own (D-028).
final voiceServiceProvider = Provider<VoiceService>((ref) => FakeVoiceService.demo());

/// What the phone supports, for the Voice language row. Never prompts for a
/// permission, so recognition may be unknown until the first conversation.
final voiceLocalesProvider = FutureProvider.autoDispose<VoiceLocales>(
  (ref) => ref.watch(voiceServiceProvider).availableLocales(),
);

final sessionRepositoryProvider =
    Provider<SessionRepository>((ref) => DemoSessionRepository());

final sessionProvider = StreamProvider<Session>(
  (ref) => ref.watch(sessionRepositoryProvider).watch(),
);

/// Custom claim `admin: true` on the signed-in account.
final isAdminProvider = Provider<bool>(
  (ref) => ref.watch(sessionProvider).value?.user?.isAdmin ?? false,
);

final adminRepositoryProvider = Provider<AdminRepository>(
  (ref) => DemoAdminRepository(ref.read(nowProvider)),
);

/// Billing and usage for a month ("YYYY-MM"). Errors are shown with a Retry
/// button instead of being retried automatically.
final adminDashboardProvider = FutureProvider.autoDispose.family<AdminDashboard, String>(
  (ref, month) => ref.watch(adminRepositoryProvider).dashboard(month),
  retry: (_, _) => null,
);

final householdRepositoryProvider = Provider<HouseholdRepository>(
  (ref) => DemoHouseholdRepository(ref.read(nowProvider)),
);

final homeProvider = StreamProvider<Home?>(
  (ref) => ref.watch(householdRepositoryProvider).watchHome(),
);

final membersProvider = StreamProvider<List<Member>>(
  (ref) => ref.watch(householdRepositoryProvider).watchMembers(),
);

final transactionsProvider = StreamProvider<List<Transaction>>(
  (ref) => ref.watch(householdRepositoryProvider).watchTransactions(),
);

final customCategoriesProvider = StreamProvider<List<Category>>(
  (ref) => ref.watch(householdRepositoryProvider).watchCustomCategories(),
);

/// Built-in defaults followed by the household's custom categories.
final categoriesProvider = Provider<List<Category>>((ref) {
  final custom = ref.watch(customCategoriesProvider).value ?? const <Category>[];
  final customIds = {for (final c in custom) c.id};
  return [
    ...defaultCategories.where((c) => !customIds.contains(c.id)),
    ...custom,
  ];
});

final categoryByIdProvider = Provider<Map<String, Category>>(
  (ref) => {for (final c in ref.watch(categoriesProvider)) c.id: c},
);

final budgetsProvider = StreamProvider<List<CategoryBudget>>(
  (ref) => ref.watch(householdRepositoryProvider).watchBudgets(),
);

final tagsProvider = StreamProvider<List<Tag>>(
  (ref) => ref.watch(householdRepositoryProvider).watchTags(),
);

final tagByIdProvider = Provider<Map<String, Tag>>(
  (ref) => {for (final t in ref.watch(tagsProvider).value ?? const <Tag>[]) t.id: t},
);

/// Display name for a member id; never the raw id.
final memberNameProvider = Provider<String Function(String)>((ref) {
  final members = {
    for (final m in ref.watch(membersProvider).value ?? const <Member>[]) m.id: m,
  };
  return (id) {
    final m = members[id];
    if (m == null) return 'Member';
    if (m.name.trim().isNotEmpty) return m.name;
    return m.email?.split('@').first ?? 'Member';
  };
});

/// Null while the first transactions snapshot is loading.
final homeInsightsProvider = Provider<HomeInsights?>((ref) {
  final txs = ref.watch(transactionsProvider).value;
  if (txs == null) return null;
  final cats = ref.watch(categoryByIdProvider);
  return HomeInsights(
    transactions: txs,
    now: ref.watch(nowProvider),
    budgets: ref.watch(budgetsProvider).value ?? const [],
    memberIds: ref.watch(homeProvider).value?.memberIds ?? const [],
    categoryName: (id) => cats[id]?.name,
    memberName: ref.watch(memberNameProvider),
  );
});

/// Household activity for the signed-in user: notifications addressed to
/// another member (a report is ready, D-033) are left out.
final notificationsProvider = StreamProvider<List<HouseholdNotification>>((ref) {
  final repo = ref.watch(householdRepositoryProvider);
  final me = repo.currentUserId;
  return repo.watchNotifications().map((list) => [for (final n in list) if (n.isFor(me)) n]);
});

/// Notifications from other members that the current user has not read.
final unreadNotificationsProvider = Provider<List<HouseholdNotification>>((ref) {
  final me = ref.watch(householdRepositoryProvider).currentUserId;
  return [
    for (final n in ref.watch(notificationsProvider).value ?? const <HouseholdNotification>[])
      if (n.createdBy != me && !n.readBy.contains(me)) n,
  ];
});

final agentRepositoryProvider = Provider<AgentRepository>((ref) {
  final cats = ref.watch(categoryByIdProvider);
  return DemoAgentRepository(
    ref.watch(householdRepositoryProvider),
    () => ref.read(transactionsProvider).value ?? const [],
    ref.watch(nowProvider),
    (id) => cats[id]?.name ?? 'Uncategorized',
  );
});

/// The signed-in user's past assistant conversations (personal, D-025).
final agentHistoryRepositoryProvider = Provider<AgentHistoryRepository>(
  (ref) => DemoAgentHistoryRepository(ref.read(nowProvider)),
);

/// Past conversations, most recently updated first.
final agentThreadsProvider = StreamProvider.autoDispose<List<AgentThreadSummary>>(
  (ref) => ref.watch(agentHistoryRepositoryProvider).watchThreads(),
);

/// Null unless the app runs against a real Firebase project.
final pushServiceProvider = Provider<PushService?>((ref) => null);

final insightCardsProvider = StreamProvider<List<InsightCard>>(
  (ref) => ref.watch(householdRepositoryProvider).watchInsights(),
);

// ------------------------------------------------------------ reports

/// Saved expense reports (D-033). Demo data until `backend.dart` swaps in Firestore.
final reportsRepositoryProvider = Provider<ReportsRepository>(
  (ref) => DemoReportsRepository(ref.read(nowProvider)),
);

/// Monthly reports first, then custom ones, newest first.
final reportsProvider = StreamProvider.autoDispose<List<ReportSummary>>(
  (ref) => ref.watch(reportsRepositoryProvider).watchReports(),
);

final reportProvider = StreamProvider.autoDispose.family<Report?, String>(
  (ref, id) => ref.watch(reportsRepositoryProvider).watchReport(id),
);

// ------------------------------------------------------------ account balances

/// Account balances (D-035). Demo data until `backend.dart` swaps in Firestore.
final accountsRepositoryProvider = Provider<AccountsRepository>(
  (ref) => DemoAccountsRepository(ref.read(nowProvider)),
);

/// Every account in the home. Shown to the household only: never read by the
/// assistant, reports or insights.
final accountsProvider = StreamProvider<List<Account>>(
  (ref) => ref.watch(accountsRepositoryProvider).watchAccounts(),
);

/// One reading per day for an account, newest first.
final accountHistoryProvider = StreamProvider.autoDispose.family<List<BalancePoint>, String>(
  (ref, id) => ref.watch(accountsRepositoryProvider).watchHistory(id),
);

/// Opens a `tel:` or `sms:` link in the phone's own app (the Refresh
/// shortcut). False when nothing could open it. Replaced in tests.
final linkOpenerProvider = Provider<Future<bool> Function(Uri)>(
  (ref) => (uri) async {
    try {
      return await launcher.launchUrl(uri);
    } catch (_) {
      return false;
    }
  },
);

// ------------------------------------------------------------ bank SMS

final smsDetectionProvider = Provider<SmsDetection>((ref) => const SmsDetection());

/// Firebase client ids for the native auto-add worker (D-029). Null in demo
/// and emulator builds, where nothing is written natively and every detected
/// entry goes to review. `backend.dart` sets it for the real project.
final smsFirebaseConfigProvider = Provider<Map<String, String>?>((ref) => null);

/// The household's SMS lookup table (history, reply words, quick
/// suggestions); null until the entries have loaded.
final smsTableProvider = Provider<SmsCategoryTable?>((ref) {
  final txs = ref.watch(transactionsProvider).value;
  if (txs == null) return null;
  return buildCategoryTable(txs, ref.watch(categoriesProvider));
});

/// The lookup table pushed to Android; null until signed in to a household.
final smsCategoryTableProvider = Provider<Map<String, Object?>?>((ref) {
  final session = ref.watch(sessionProvider).value;
  final user = session?.user;
  final table = ref.watch(smsTableProvider);
  if (user == null || session?.homeId == null || table == null) return null;
  return table.toJson(
    homeId: session!.homeId,
    userId: user.id,
    userEmail: user.email,
    firebase: ref.watch(smsFirebaseConfigProvider),
  );
});

/// Detected entries waiting for review (Android). Empty where unsupported.
/// Invalidated when the app resumes and after each review action.
final smsReviewQueueProvider = FutureProvider<List<DetectedEntry>>((ref) async {
  try {
    return await ref.watch(smsDetectionProvider).reviewQueue();
  } catch (_) {
    return const [];
  }
});
