import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../ui/app_theme.dart';
import '../ui/components.dart';
import '../ui/notifier.dart';
import '../app/app_shell_controller.dart';
import '../app/flow_widgets.dart';
import '../core/formatting/display_formatters.dart';
import '../features/workspace/workspace_watcher.dart';
import '../features/home/home_page.dart';
import '../features/home/home_dashboard.dart';
import 'more_menu.dart';
import '../features/identity/identity_service.dart';
import '../features/legal/legal_content.dart';
import '../features/legal/legal_pages.dart';

import '../core/config/app_config.dart';
import '../core/config/environment_check.dart';
import '../features/diagnostics/environment_page.dart';
import '../features/agreements/create_agreement_page.dart';
import '../features/agreements/join_agreement_page.dart';
import '../features/artifacts/verify_bundle_page.dart';
import '../features/workspace/agreement_vault.dart';
import '../features/workspace/vault_storage_factory.dart';
import '../features/workspace/vault_dialog.dart';
import '../features/workspace/workspace_repository.dart';
import '../features/workspace/workspace_service.dart';
import '../features/workspace/workspace_history_page.dart';
import '../features/workspace/workspace_detail_page.dart';
import '../core/models/agreement.dart';
import '../core/models/identity_evidence.dart';
import '../core/models/identity_profile.dart';
import '../features/sessions/session_models.dart';

class CivilTrustApp extends StatefulWidget {
  const CivilTrustApp({this.verificationOnly = kIsWeb, super.key});

  final bool verificationOnly;

  @override
  State<CivilTrustApp> createState() => _CivilTrustAppState();
}

class _CivilTrustAppState extends State<CivilTrustApp> {
  ThemeMode _themeMode = ThemeMode.system;

  void _cycleTheme() {
    setState(() {
      _themeMode = switch (_themeMode) {
        ThemeMode.system => ThemeMode.dark,
        ThemeMode.dark => ThemeMode.light,
        ThemeMode.light => ThemeMode.system,
      };
    });
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'CivilTrust',
    theme: buildAppTheme(),
    darkTheme: buildDarkAppTheme(),
    themeMode: _themeMode,
    locale: const Locale('vi', 'VN'),
    supportedLocales: const [Locale('vi', 'VN'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: CivilTrustHome(
      themeMode: _themeMode,
      onCycleTheme: _cycleTheme,
      verificationOnly: widget.verificationOnly,
    ),
  );
}

class CivilTrustHome extends StatefulWidget {
  const CivilTrustHome({
    this.themeMode = ThemeMode.system,
    this.onCycleTheme,
    this.verificationOnly = kIsWeb,
    super.key,
  });

  final ThemeMode themeMode;
  final VoidCallback? onCycleTheme;
  final bool verificationOnly;

  @override
  State<CivilTrustHome> createState() => _CivilTrustHomeState();
}

class _CivilTrustHomeState extends State<CivilTrustHome>
    with WidgetsBindingObserver {
  final config = AppConfig.fromEnvironment();
  late final vault = AgreementVault(createVaultStorage());
  late final workspaceRepository = WorkspaceRepository(
    config.coordinatorBaseUrl,
  );
  late final workspace = WorkspaceService(vault, workspaceRepository);
  late final watcher = WorkspaceWatcher(workspace);
  int _announced = 0;
  late final AppShellController shell = AppShellController(
    verificationOnly: widget.verificationOnly,
    initialFragment: Uri.base.fragment,
  );
  final _bodyKey = GlobalKey(debugLabel: 'civiltrust-body');

  @override
  void initState() {
    super.initState();
    shell.addListener(changed);
    vault.addListener(changed);
    watcher.addListener(_watcherChanged);
    WidgetsBinding.instance.addObserver(this);
  }

  void _handleBack() {
    if (!shell.handleBack()) {
      SystemNavigator.pop();
    }
  }

  void changed() {
    if (mounted) setState(() {});
  }

  /// Announces newly detected remote changes once, with a shortcut to open.
  void _watcherChanged() {
    if (!mounted) return;
    final unread = watcher.unread;
    if (unread > _announced && watcher.notifications.isNotEmpty) {
      final latest = watcher.notifications.first;
      showAppToast(
        context,
        latest.message,
        tone: latest.needsAction ? AppTone.warning : AppTone.info,
        actionLabel: 'Mở',
        onAction: () => _openFromNotification(latest),
      );
    }
    _announced = unread;
    setState(() {});
  }

  Future<void> _openFromNotification(AppNotification item) async {
    try {
      await openRecord(item.localId);
    } catch (e) {
      if (mounted) {
        showAppToast(context, friendlyError(e), tone: AppTone.danger);
      }
    }
  }

  Future<void> showNotifications() => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheet) => ListenableBuilder(
      listenable: watcher,
      builder: (sheet, _) {
        final items = watcher.notifications;
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheet).height * 0.75,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Thông báo',
                        style: Theme.of(sheet).textTheme.headlineSmall,
                      ),
                    ),
                    if (watcher.unread > 0)
                      TextButton(
                        onPressed: watcher.markAllRead,
                        child: const Text('Đánh dấu đã đọc'),
                      ),
                  ],
                ),
              ),
              if (!vault.unlocked)
                const EmptyState(
                  icon: Icons.lock_outline,
                  title: 'Mở kho để nhận thông báo',
                  message: 'App chỉ kiểm tra thay đổi khi kho hợp đồng đang mở và app đang hiển thị.',
                )
              else if (items.isEmpty)
                const EmptyState(
                  icon: Icons.notifications_none,
                  title: 'Chưa có thông báo mới',
                  message: 'App tự kiểm tra khoảng mỗi 45 giây khi đang mở. Mở hồ sơ để xem trạng thái mới nhất.',
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: items.length,
                    separatorBuilder: (_, _) =>
                        const Divider(height: 1, indent: 72),
                    itemBuilder: (_, i) {
                      final item = items[i];
                      final palette = AppPalette.of(sheet);
                      return InkWell(
                        onTap: () {
                          Navigator.pop(sheet);
                          _openFromNotification(item);
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 12,
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: item.needsAction
                                      ? AppColors.alert.withValues(alpha: 0.12)
                                      : palette.fill,
                                  borderRadius: AppRadius.medium,
                                ),
                                child: Icon(
                                  item.needsAction
                                      ? Icons.notification_important_outlined
                                      : Icons.notifications_none,
                                  size: 20,
                                  color: item.needsAction
                                      ? palette.alertText
                                      : palette.ink,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.title,
                                      style: TextStyle(
                                        fontSize: 15,
                                        color: palette.ink,
                                        fontWeight: item.read
                                            ? FontWeight.w500
                                            : FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      item.message,
                                      style: TextStyle(
                                        fontSize: 13,
                                        height: 1.4,
                                        color: palette.body,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      DisplayFormatters.dateTime(item.at),
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: palette.muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (!item.read)
                                const Padding(
                                  padding: EdgeInsets.only(left: 8, top: 6),
                                  child: Icon(
                                    Icons.circle,
                                    size: 10,
                                    color: AppColors.signal,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              const SizedBox(height: 12),
            ],
          ),
        );
      },
    ),
  );

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) {
      // Only a real shutdown drops the key; backgrounding keeps it in memory.
      watcher.setActive(false);
      vault.lock();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      // Stop polling while the app is not visible, but keep the vault open.
      watcher.setActive(false);
    } else if (state == AppLifecycleState.resumed) {
      watcher.setActive(true);
    }
  }

  @override
  void dispose() {
    shell.removeListener(changed);
    shell.dispose();
    vault.removeListener(changed);
    watcher.removeListener(_watcherChanged);
    watcher.dispose();
    WidgetsBinding.instance.removeObserver(this);
    vault.dispose();
    workspaceRepository.close();
    super.dispose();
  }

  Future<bool> unlock() => unlockVaultDialog(context, vault);
  Future<void> saveForm(Map<String, dynamic> form, bool explicit) async {
    if (!vault.unlocked && (!explicit || !await unlock())) {
      if (explicit) throw StateError('Chưa mở kho; bản nháp chưa lưu.');
      return;
    }
    await vault.put(form['localId'] as String, form);
  }

  Future<void> openRecord(String id) async {
    final local = workspace.record(id);
    await workspace.validator.validateInBackground(workspace.session(local));
    if (!{'partyA', 'partyB'}.contains(local['role'])) {
      throw const FormatException('Vai trò hồ sơ không hợp lệ.');
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => WorkspaceDetailPage(
          service: workspace,
          localId: id,
          config: config,
          unlock: unlock,
          copyDraft: resumeForm,
        ),
      ),
    );
    // The detail page syncs on open; the stored copy is now current.
    watcher.markSeen(id);
  }

  Future<void> prepared(
    AgreementDraft draft,
    String formId,
    IdentityProfile? profile,
    String? bacKey,
    IdentityEvidence? evidence,
  ) async {
    if (!await unlock()) {
      throw StateError(
        'Chưa mở kho; không tạo phiên để tránh mất quyền truy cập.',
      );
    }
    final local = await workspace.create(
      draft,
      formId: formId,
      identityProfile: profile,
      bacKey: bacKey,
      creatorIdentity: evidence,
    );
    final previous = vault.records
        .where((r) => r['localId'] == formId)
        .firstOrNull;
    if (previous != null) {
      await vault.put(formId, {
        ...previous,
        'submittedSession': local['localId'],
      });
    }
    await openRecord(local['localId'] as String);
  }

  Future<void> resumeForm(Map<String, dynamic> form) async {
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Tiếp tục bản nháp')),
          body: CreateAgreementPage(
            config: config,
            vault: vault,
            onUnlockVault: unlock,
            initialForm: form,
            vaultUnlocked: vault.unlocked,
            onPrepared: prepared,
            onSaveForm: saveForm,
          ),
        ),
      ),
    );
  }

  Future<void> joinWorkspace(SessionCapabilities invite) async {
    if (!await unlock()) throw StateError('Chưa mở kho; chưa nhận phiên.');
    final local = await workspace.join(invite);
    await openRecord(local['localId'] as String);
  }

  static const _webDestinations = [
    (Icons.home_outlined, Icons.home, 'Trang chủ', 'Trang chủ'),
    (
      Icons.verified_user_outlined,
      Icons.verified_user,
      'Kiểm tra',
      'Kiểm tra hợp đồng',
    ),
  ];

  List<(IconData, IconData, String, String)> get _activeDestinations =>
      widget.verificationOnly ? _webDestinations : _destinations;
  static const _destinations = [
    (Icons.home_outlined, Icons.home, 'Trang chủ', 'Trang chủ'),
    (Icons.qr_code_2, Icons.qr_code_2, 'Tham gia', 'Tham gia ký'),
    (Icons.folder_outlined, Icons.folder, 'Hồ sơ', 'Hồ sơ hợp đồng'),
    (
      Icons.verified_user_outlined,
      Icons.verified_user,
      'Kiểm tra',
      'Kiểm tra hợp đồng',
    ),
  ];

  final _templateTrigger = ValueNotifier<String?>(null);
  final _createFlowActive = ValueNotifier<bool>(false);

  void openTools() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        appBar: AppBar(title: const Text('Công cụ & chẩn đoán')),
        body: EnvironmentPage(config: config),
      ),
    ),
  );

  /// "+" in the nav bar: open the template chooser (Figma S04).
  void startCreate() {
    shell.goTo(AppShellController.homeTab);
    _templateTrigger.value = '*';
  }

  Future<void> showMoreMenu([List<MoreMenuEntry> extra = const []]) {
    var mode = widget.themeMode;
    return showMoreMenuSheet(
      context,
      () => [
        ...extra,
        if (widget.onCycleTheme != null)
          MoreMenuEntry(
            icon: switch (mode) {
              ThemeMode.system => Icons.brightness_auto_outlined,
              ThemeMode.light => Icons.light_mode_outlined,
              ThemeMode.dark => Icons.dark_mode_outlined,
            },
            title: switch (mode) {
              ThemeMode.system => 'Giao diện: Theo hệ thống',
              ThemeMode.light => 'Giao diện: Sáng',
              ThemeMode.dark => 'Giao diện: Tối',
            },
            subtitle: 'Bấm để đổi sáng / tối',
            keepOpen: true,
            onTap: () {
              widget.onCycleTheme!();
              mode = switch (mode) {
                ThemeMode.system => ThemeMode.dark,
                ThemeMode.dark => ThemeMode.light,
                ThemeMode.light => ThemeMode.system,
              };
            },
          ),
        MoreMenuEntry(
          icon: Icons.help_outline,
          title: 'Câu hỏi thường gặp',
          onTap: () => openLegalPage(context, const FaqPage()),
        ),
        MoreMenuEntry(
          icon: Icons.description_outlined,
          title: 'Điều khoản sử dụng',
          onTap: () => openLegalPage(
            context,
            const LegalDocumentPage(document: termsOfUse),
          ),
        ),
        MoreMenuEntry(
          icon: Icons.verified_user_outlined,
          title: 'Chính sách quyền riêng tư',
          onTap: () => openLegalPage(
            context,
            const LegalDocumentPage(document: privacyPolicy),
          ),
        ),
        MoreMenuEntry(
          icon: Icons.tune,
          title: 'Công cụ & chẩn đoán',
          subtitle: 'Kết nối, thử VietQR, NFC',
          onTap: openTools,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final issues = checkEnvironment(config, Uri.base, isWeb: kIsWeb)
        .where(
          (issue) =>
              {'Coordinator', 'Trang Web', 'Môi trường'}.contains(issue.target),
        )
        .toList();
    Widget unavailable(String action) => _ServiceUnavailable(
      action: action,
      issues: issues,
      onDetails: openTools,
    );
    void go(int tab) => shell.goTo(tab);
    final pages = widget.verificationOnly
        ? [
            HomePage(
              onCreate: () => go(1),
              onJoin: () => go(1),
              onRecords: () => go(1),
              onVerify: () => go(1),
              mockIdentity: config.identityMode == IdentityMode.mock,
              verificationOnly: true,
            ),
            VerifyBundlePage(config: config),
          ]
        : [
            issues.isNotEmpty
                ? unavailable('tạo hợp đồng')
                : CreateAgreementPage(
                    config: config,
                    vault: vault,
                    onUnlockVault: unlock,
                    vaultUnlocked: vault.unlocked,
                    onPrepared: prepared,
                    onSaveForm: saveForm,
                    backController: shell.backControllerFor(
                      AppShellController.homeTab,
                    ),
                    templateTrigger: _templateTrigger,
                    flowActive: _createFlowActive,
                    homeBuilder: (context, start) => HomeDashboard(
                      service: workspace,
                      onTemplate: start,
                      onOpenRecord: (summary) async {
                        try {
                          if (summary.isDraft) {
                            await resumeForm(summary.record);
                          } else {
                            await openRecord(summary.localId);
                          }
                        } catch (e) {
                          if (mounted) {
                            showAppToast(
                              this.context,
                              friendlyError(e),
                              tone: AppTone.danger,
                            );
                          }
                        }
                      },
                      onSeeAll: () => go(AppShellController.recordsTab),
                      onUnlock: unlock,
                      onNotifications: showNotifications,
                      unread: watcher.unread,
                      hasUpdate: watcher.hasUpdate,
                    ),
                  ),
            issues.isNotEmpty
                ? unavailable('tham gia ký')
                : JoinAgreementPage(
                    config: config,
                    onWorkspaceInvite: joinWorkspace,
                    backController: shell.backControllerFor(
                      AppShellController.joinTab,
                    ),
                  ),
            WorkspaceHistoryPage(
              service: workspace,
              hasUpdate: watcher.hasUpdate,
              unlock: unlock,
              open: openRecord,
              resumeForm: resumeForm,
              onMore: showMoreMenu,
            ),
            VerifyBundlePage(config: config),
          ];
    final width = MediaQuery.sizeOf(context).width;
    final useRail = width >= AppBreakpoints.rail;
    final extended = width >= AppBreakpoints.extendedRail;
    // GlobalKey keeps page state (e.g. a half-filled form) when the layout
    // switches between bottom bar and rail on resize/rotation.
    final body = SafeArea(
      bottom: false,
      child: Center(
        key: _bodyKey,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1060),
          child: IndexedStack(index: shell.currentTab, children: pages),
        ),
      ),
    );
    final hasPlus = !widget.verificationOnly;
    int toNavIndex(int tab) => hasPlus && tab >= 2 ? tab + 1 : tab;
    int toTab(int index) => hasPlus && index >= 2 ? index - 1 : index;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: Title(
        title: watcher.unread == 0
            ? 'CivilTrust'
            : '(${watcher.unread}) CivilTrust',
        color: AppColors.ink,
        child: ValueListenableBuilder<bool>(
          valueListenable: _createFlowActive,
          builder: (context, flowActive, _) {
            final hideNav =
                flowActive && shell.currentTab == AppShellController.homeTab;
            return Scaffold(
              body: useRail
                  ? Row(
                      children: [
                        NavigationRail(
                          selectedIndex: shell.currentTab,
                          onDestinationSelected: go,
                          extended: extended,
                          labelType: extended
                              ? NavigationRailLabelType.none
                              : NavigationRailLabelType.all,
                          minExtendedWidth: 220,
                          leading: hasPlus
                              ? Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: AppSpacing.md,
                                  ),
                                  child: _PlusButton(onPressed: startCreate),
                                )
                              : null,
                          destinations: [
                            for (final d in _activeDestinations)
                              NavigationRailDestination(
                                icon: Icon(d.$1),
                                selectedIcon: Icon(d.$2),
                                label: Text(d.$3),
                              ),
                          ],
                        ),
                        VerticalDivider(
                          width: 1,
                          color: AppPalette.of(context).line,
                        ),
                        Expanded(child: body),
                      ],
                    )
                  : body,
              bottomNavigationBar: useRail || hideNav
                  ? null
                  : DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border(
                          top: BorderSide(color: AppPalette.of(context).line),
                        ),
                      ),
                      child: NavigationBar(
                        selectedIndex: toNavIndex(shell.currentTab),
                        onDestinationSelected: (index) => go(toTab(index)),
                        destinations: [
                          for (final (i, d) in _activeDestinations.indexed) ...[
                            if (hasPlus && i == 2)
                              Center(
                                child: _PlusButton(onPressed: startCreate),
                              ),
                            NavigationDestination(
                              icon: Icon(d.$1),
                              selectedIcon: Icon(d.$2),
                              label: d.$3,
                              tooltip: d.$4,
                            ),
                          ],
                        ],
                      ),
                    ),
            );
          },
        ),
      ),
    );
  }
}

/// Black rounded "+" in the middle of the Figma nav bar.
class _PlusButton extends StatelessWidget {
  const _PlusButton({required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Tooltip(
      message: 'Tạo hợp đồng mới',
      child: Semantics(
        button: true,
        label: 'Tạo hợp đồng mới',
        excludeSemantics: true,
        onTap: onPressed,
        child: Material(
          color: palette.ink,
          borderRadius: AppRadius.large,
          child: InkWell(
            borderRadius: AppRadius.large,
            onTap: onPressed,
            child: SizedBox(
              width: 48,
              height: 48,
              child: Icon(
                Icons.add,
                size: 28,
                color: dark ? AppColors.ink : Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ServiceUnavailable extends StatelessWidget {
  const _ServiceUnavailable({
    required this.action,
    required this.issues,
    required this.onDetails,
  });
  final String action;
  final List<EnvironmentIssue> issues;
  final VoidCallback onDetails;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
    children: [
      Icon(
        Icons.cloud_off_outlined,
        size: 48,
        color: AppTone.warning.foreground,
      ),
      const SizedBox(height: 12),
      Text(
        'Chưa thể $action',
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.headlineMedium,
      ),
      const SizedBox(height: 8),
      const Text(
        'Dịch vụ điều phối phiên ký chưa được cấu hình đúng cho địa chỉ này, '
        'nên app tạm khóa thao tác để không tạo phiên lỗi. Bạn vẫn có thể '
        'mở Hồ sơ đã lưu hoặc kiểm chứng gói ZIP.',
        textAlign: TextAlign.center,
      ),
      const SizedBox(height: 20),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Dành cho người quản trị',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              for (final issue in issues)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text('• ${issue.target}: ${issue.message}'),
                ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 16),
      OutlinedButton.icon(
        onPressed: onDetails,
        icon: const Icon(Icons.build_outlined),
        label: const Text('Xem chi tiết kỹ thuật'),
      ),
    ],
  );
}
