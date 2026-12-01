import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ticket_flutter/core/routing/app_router.dart';
import 'package:ticket_flutter/core/storage/auth_storage.dart';
import 'package:ticket_flutter/core/theme/app_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProviderScope(child: TicketWorkspaceApp()));
}

class TicketWorkspaceApp extends ConsumerWidget {
  const TicketWorkspaceApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(authProvider.select((s) => s.themeMode));
    final router = ref.watch(appRouterProvider);

    return MaterialApp.router(
      title: 'Kanavu QA',
      debugShowCheckedModeBanner: false,
      scrollBehavior: const MaterialScrollBehavior().copyWith(scrollbars: false),
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: themeMode,
      routerConfig: router,
    );
  }
}
