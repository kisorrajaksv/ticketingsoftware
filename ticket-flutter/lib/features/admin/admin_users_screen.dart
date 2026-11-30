import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/network/dio_client.dart';
import '../../core/storage/auth_storage.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/responsive_shell.dart';
import '../../shared/widgets/status_badge.dart';

class AdminUsersScreen extends ConsumerStatefulWidget {
  const AdminUsersScreen({super.key, required this.currentPath});

  final String currentPath;

  @override
  ConsumerState<AdminUsersScreen> createState() => _AdminUsersScreenState();
}

class _AdminUsersScreenState extends ConsumerState<AdminUsersScreen> {
  static const _protectedEmails = {'admin@gmail.com'};
  static const _departments = [
    'Quality Assurance',
    'Development',
    'Management',
  ];
  static const _roles = [
    'Admin',
    'Manager',
    'QA Lead',
    'QA Member',
    'Developer',
    'Project Lead',
  ];

  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _users = [];

  String _search = '';
  String _departmentFilter = 'All';
  String _roleFilter = 'All';
  String _statusFilter = 'All';
  String _sortBy = 'default';
  bool _gridView = false;

  @override
  void initState() {
    super.initState();
    _fetchUsers();
  }

  Future<void> _fetchUsers() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final dio = ref.read(dioClientProvider).dio;
      final res = await dio.get<List<dynamic>>('/admin/users');
      final list = (res.data ?? [])
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();
      if (!mounted) return;
      setState(() => _users = list);
    } catch (err) {
      if (!mounted) return;
      setState(() => _error = DioClient.parseError(err).message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<Map<String, dynamic>> get _filteredUsers {
    final q = _search.trim().toLowerCase();
    final filtered = _users.where((u) {
      final name = (u['full_name'] ?? '').toString().toLowerCase();
      final email = (u['email'] ?? '').toString().toLowerCase();
      final empId = (u['emp_id'] ?? '').toString().toLowerCase();
      final role = (u['role'] ?? '').toString();
      final dept = (u['department'] ?? '').toString();
      final status = (u['status'] ?? 'Active').toString();

      if (q.isNotEmpty &&
          !name.contains(q) &&
          !email.contains(q) &&
          !empId.contains(q) &&
          !role.toLowerCase().contains(q) &&
          !dept.toLowerCase().contains(q)) {
        return false;
      }
      if (_departmentFilter != 'All' && dept != _departmentFilter) return false;
      if (_roleFilter != 'All' && role != _roleFilter) return false;
      if (_statusFilter != 'All' && status != _statusFilter) return false;
      return true;
    }).toList();

    if (_sortBy == 'name') {
      filtered.sort(
        (a, b) => (a['full_name'] ?? '').toString().compareTo(
          (b['full_name'] ?? '').toString(),
        ),
      );
    } else if (_sortBy == 'empid') {
      filtered.sort(
        (a, b) => (a['emp_id'] ?? '').toString().compareTo(
          (b['emp_id'] ?? '').toString(),
        ),
      );
    } else if (_sortBy == 'role') {
      filtered.sort(
        (a, b) => (a['role'] ?? '').toString().compareTo(
          (b['role'] ?? '').toString(),
        ),
      );
    }
    return filtered;
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? AppColors.danger : AppColors.sidebarBase,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  String _formatJoined(dynamic raw) {
    final text = (raw ?? '').toString().trim();
    if (text.isEmpty) return '—';
    final parsed = DateTime.tryParse(text);
    if (parsed == null) return text;
    return DateFormat('dd/MM/yyyy').format(parsed.toLocal());
  }

  void _openPermissionsDialog() {
    const permissions = [
      (
        'Admin / Super Admin',
        'Full access to employees, roles, system security, and workspace.',
      ),
      (
        'Manager / QA Lead',
        'Manage projects, team members, tickets, reports, and approvals.',
      ),
      (
        'Project Lead',
        'Oversee assigned projects, testing requests, and release sign-off.',
      ),
      (
        'QA Member',
        'Execute live QA test sheets, upload proof, and raise defect tickets.',
      ),
      (
        'Developer',
        'Resolve assigned bug tickets, attach fixes, and submit verification notes.',
      ),
    ];

    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: AppColors.primarySoft,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.shield_outlined,
                        color: AppColors.primary,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text(
                        'Role Permissions Matrix',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(Icons.close, size: 20),
                    ),
                  ],
                ),
                const Divider(height: 22),
                for (final entry in permissions) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.$1,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          entry.$2,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Align(
                  alignment: Alignment.centerRight,
                  child: ElevatedButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text('Close'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openViewUserDialog(Map<String, dynamic> user) {
    final name = (user['full_name'] ?? 'Unnamed').toString();
    final email = (user['email'] ?? '').toString();
    final empId = (user['emp_id'] ?? '—').toString();
    final role = (user['role'] ?? 'QA Member').toString();
    final dept = (user['department'] ?? '—').toString();
    final phone = (user['phone'] ?? '—').toString();
    final status = (user['status'] ?? 'Active').toString();
    final joined = _formatJoined(user['created_at']);

    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 20,
                      backgroundColor: AppColors.success,
                      child: Text(
                        name.isNotEmpty ? name[0].toUpperCase() : 'U',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            style: const TextStyle(
                              fontSize: 16.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            email,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(Icons.close, size: 20),
                    ),
                  ],
                ),
                const Divider(height: 22),
                _DetailRow(label: 'Employee ID', value: empId),
                _DetailRow(label: 'Department', value: dept),
                _DetailRow(label: 'Role', value: role),
                _DetailRow(label: 'Status', value: status),
                _DetailRow(label: 'Phone', value: phone.isEmpty ? '—' : phone),
                _DetailRow(label: 'Joined', value: joined),
                const SizedBox(height: 18),
                Align(
                  alignment: Alignment.centerRight,
                  child: ElevatedButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text('Done'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openUserDialog({Map<String, dynamic>? existing}) async {
    final isEdit = existing != null;
    final nameCtrl = TextEditingController(
      text: (existing?['full_name'] ?? '').toString(),
    );
    final emailCtrl = TextEditingController(
      text: (existing?['email'] ?? '').toString(),
    );
    final empIdCtrl = TextEditingController(
      text: (existing?['emp_id'] ?? '').toString(),
    );
    final phoneCtrl = TextEditingController(
      text: (existing?['phone'] ?? '').toString(),
    );

    String department = _departments.contains(existing?['department'])
        ? existing!['department'].toString()
        : _departments.first;
    String role = _roles.contains(existing?['role'])
        ? existing!['role'].toString()
        : 'QA Member';
    String status = (existing?['status'] ?? 'Active').toString() == 'Inactive'
        ? 'Inactive'
        : 'Active';

    String? formError;
    bool saving = false;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            Future<void> submit() async {
              final fullName = nameCtrl.text.trim();
              final email = emailCtrl.text.trim();
              if (fullName.isEmpty || email.isEmpty) {
                setDialogState(
                  () => formError = 'Full name and email are required.',
                );
                return;
              }
              if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
                setDialogState(
                  () => formError = 'Please enter a valid email address.',
                );
                return;
              }

              setDialogState(() {
                saving = true;
                formError = null;
              });

              try {
                final dio = ref.read(dioClientProvider).dio;
                final payload = <String, dynamic>{
                  'full_name': fullName,
                  'email': email,
                  'emp_id': empIdCtrl.text.trim().isEmpty
                      ? null
                      : empIdCtrl.text.trim(),
                  'phone': phoneCtrl.text.trim(),
                  'department': department,
                  'role': role,
                  'status': status,
                };

                if (isEdit) {
                  await dio.put(
                    '/admin/users/${existing['id']}',
                    data: payload,
                  );
                  if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
                  _showSnack('Updated $fullName successfully.');
                } else {
                  final res = await dio.post<Map<String, dynamic>>(
                    '/admin/users',
                    data: payload,
                  );
                  final tempPass = res.data?['temporary_password']?.toString();
                  final emailOk = res.data?['email_status']?['success'] == true;
                  if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
                  if (emailOk) {
                    _showSnack('Created $fullName and sent invite email.');
                  } else if (tempPass != null && tempPass.isNotEmpty) {
                    _showSnack(
                      'Created $fullName. Temporary password: $tempPass',
                    );
                  } else {
                    _showSnack('Created $fullName successfully.');
                  }
                }
                await _fetchUsers();
              } catch (err) {
                setDialogState(() {
                  saving = false;
                  formError = DioClient.parseError(err).message;
                });
              }
            }

            return Dialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                isEdit ? 'Edit Employee' : 'Add New Employee',
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                            IconButton(
                              onPressed: saving
                                  ? null
                                  : () => Navigator.of(dialogCtx).pop(),
                              icon: const Icon(Icons.close, size: 20),
                            ),
                          ],
                        ),
                        const Divider(height: 20),
                        if (formError != null) ...[
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: AppColors.dangerSoft,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              formError!,
                              style: const TextStyle(
                                color: AppColors.danger,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        TextField(
                          controller: nameCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Full Name *',
                            hintText: 'e.g. Priya Sharma',
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: emailCtrl,
                          keyboardType: TextInputType.emailAddress,
                          decoration: const InputDecoration(
                            labelText: 'Work Email *',
                            hintText: 'priya@kanavu.com',
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: empIdCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Employee ID',
                                  hintText: 'Auto or EMP-001',
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextField(
                                controller: phoneCtrl,
                                keyboardType: TextInputType.phone,
                                decoration: const InputDecoration(
                                  labelText: 'Phone',
                                  hintText: '+91 9876543210',
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                initialValue: department,
                                decoration: const InputDecoration(
                                  labelText: 'Department',
                                ),
                                items: _departments
                                    .map(
                                      (d) => DropdownMenuItem(
                                        value: d,
                                        child: Text(d),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (val) {
                                  if (val != null)
                                    setDialogState(() => department = val);
                                },
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                initialValue: role,
                                decoration: const InputDecoration(
                                  labelText: 'Role',
                                ),
                                items: _roles
                                    .map(
                                      (r) => DropdownMenuItem(
                                        value: r,
                                        child: Text(r),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (val) {
                                  if (val != null)
                                    setDialogState(() => role = val);
                                },
                              ),
                            ),
                          ],
                        ),
                        if (isEdit) ...[
                          const SizedBox(height: 14),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.canvas,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text(
                                  'Account Active',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Switch(
                                  value: status == 'Active',
                                  onChanged: (active) => setDialogState(
                                    () =>
                                        status = active ? 'Active' : 'Inactive',
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 20),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            OutlinedButton(
                              onPressed: saving
                                  ? null
                                  : () => Navigator.of(dialogCtx).pop(),
                              child: const Text('Cancel'),
                            ),
                            const SizedBox(width: 10),
                            ElevatedButton(
                              onPressed: saving ? null : submit,
                              child: saving
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : Text(
                                      isEdit
                                          ? 'Save Changes'
                                          : 'Create Employee',
                                    ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _resendInvite(Map<String, dynamic> user) async {
    try {
      final dio = ref.read(dioClientProvider).dio;
      final res = await dio.post<Map<String, dynamic>>(
        '/admin/users/${user['id']}/resend-invite',
      );
      final tempPass = res.data?['temporary_password']?.toString();
      if (res.data?['email_status']?['success'] == true) {
        _showSnack('Invitation email resent to ${user['email']}.');
      } else if (tempPass != null && tempPass.isNotEmpty) {
        _showSnack(
          'Invite generated for ${user['email']}. Temp password: $tempPass',
        );
      } else {
        _showSnack('Invite processed for ${user['email']}.');
      }
    } catch (err) {
      _showSnack(DioClient.parseError(err).message, isError: true);
    }
  }

  Future<void> _deleteUser(Map<String, dynamic> user) async {
    final email = (user['email'] ?? '').toString().toLowerCase();
    if (_protectedEmails.contains(email)) {
      _showSnack(
        'Protected system admin account cannot be deleted.',
        isError: true,
      );
      return;
    }

    final confirmed = await showConfirmDialog(
      context,
      title: 'Delete Employee',
      message:
          'Remove ${user['full_name'] ?? user['email']} from Kanavu QA? This cannot be undone.',
      confirmLabel: 'Delete',
      destructive: true,
      icon: Icons.delete_outline,
    );
    if (!confirmed) return;

    try {
      final dio = ref.read(dioClientProvider).dio;
      await dio.delete('/admin/users/${user['id']}');
      _showSnack('Removed ${user['full_name'] ?? user['email']}.');
      await _fetchUsers();
    } catch (err) {
      _showSnack(DioClient.parseError(err).message, isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(authProvider);
    final filtered = _filteredUsers;
    final total = _users.length;
    final activeCount = _users
        .where((u) => (u['status'] ?? 'Active') == 'Active')
        .length;
    final inactiveCount = total - activeCount;
    final deptCount = _users
        .map((u) => (u['department'] ?? '').toString().trim())
        .where((d) => d.isNotEmpty)
        .toSet()
        .length;

    return ResponsiveShell(
      pageTitle: 'User Management',
      currentPath: widget.currentPath,
      child: RefreshIndicator(
        onRefresh: _fetchUsers,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            _HeaderBannerCard(
              onPermissions: _openPermissionsDialog,
              onAddEmployee: () => _openUserDialog(),
            ),
            const SizedBox(height: 14),
            LayoutBuilder(
              builder: (context, constraints) {
                final kpis = [
                  _KpiMetric(
                    label: 'Total Members',
                    value: '$total',
                    pill: 'All Members',
                    icon: Icons.people_outline,
                    accentColor: AppColors.primary,
                    softColor: AppColors.primarySoft,
                  ),
                  _KpiMetric(
                    label: 'Active Members',
                    value: '$activeCount',
                    pill: 'Active',
                    icon: Icons.person_outline,
                    accentColor: AppColors.primary,
                    softColor: AppColors.primarySoft,
                  ),
                  _KpiMetric(
                    label: 'Inactive Members',
                    value: '$inactiveCount',
                    pill: 'Inactive',
                    icon: Icons.person_off_outlined,
                    accentColor: AppColors.primary,
                    softColor: AppColors.primarySoft,
                  ),
                  _KpiMetric(
                    label: 'Departments',
                    value: '$deptCount',
                    pill: 'Departments',
                    icon: Icons.apartment_outlined,
                    accentColor: AppColors.primary,
                    softColor: AppColors.primarySoft,
                  ),
                ];

                if (constraints.maxWidth >= 920) {
                  return Row(
                    children: [
                      for (var i = 0; i < kpis.length; i++) ...[
                        if (i > 0) const SizedBox(width: 12),
                        Expanded(child: _KpiAccentCard(metric: kpis[i])),
                      ],
                    ],
                  );
                }

                final cardWidth = constraints.maxWidth >= 540
                    ? (constraints.maxWidth - 12) / 2
                    : constraints.maxWidth;
                return Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: kpis
                      .map(
                        (m) => SizedBox(
                          width: cardWidth,
                          child: _KpiAccentCard(metric: m),
                        ),
                      )
                      .toList(),
                );
              },
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.border, width: 1),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final wideFilter = constraints.maxWidth >= 960;
                  final searchField = TextField(
                    onChanged: (v) => setState(() => _search = v),
                    decoration: InputDecoration(
                      hintText: 'Search by name, email, employee ID...',
                      prefixIcon: const Icon(
                        Icons.search,
                        size: 18,
                        color: AppColors.textSecondary,
                      ),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 11,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(999),
                        borderSide: const BorderSide(color: AppColors.border),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(999),
                        borderSide: const BorderSide(color: AppColors.border),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(999),
                        borderSide: const BorderSide(
                          color: AppColors.primary,
                          width: 1.5,
                        ),
                      ),
                    ),
                  );

                  final filterControls = Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _CompactFilterDropdown(
                        value: _departmentFilter,
                        width: 162,
                        items: {
                          'All': 'All Departments',
                          for (final d in _departments) d: d,
                        },
                        onChanged: (v) => setState(() => _departmentFilter = v),
                      ),
                      _CompactFilterDropdown(
                        value: _roleFilter,
                        width: 132,
                        items: {
                          'All': 'All Roles',
                          for (final r in _roles) r: r,
                        },
                        onChanged: (v) => setState(() => _roleFilter = v),
                      ),
                      _CompactFilterDropdown(
                        value: _statusFilter,
                        width: 122,
                        items: const {
                          'All': 'All Status',
                          'Active': 'Active',
                          'Inactive': 'Inactive',
                        },
                        onChanged: (v) => setState(() => _statusFilter = v),
                      ),
                      _CompactFilterDropdown(
                        value: _sortBy,
                        width: 120,
                        items: const {
                          'default': 'Sort by',
                          'name': 'Name (A-Z)',
                          'empid': 'Employee ID',
                          'role': 'Role',
                        },
                        onChanged: (v) => setState(() => _sortBy = v),
                      ),
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: AppColors.canvas,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: IconButton(
                          padding: EdgeInsets.zero,
                          tooltip: _gridView ? 'Table View' : 'Card Grid View',
                          onPressed: () =>
                              setState(() => _gridView = !_gridView),
                          icon: Icon(
                            _gridView
                                ? Icons.table_rows_outlined
                                : Icons.grid_view_outlined,
                            size: 18,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  );

                  if (wideFilter) {
                    return Row(
                      children: [
                        Expanded(child: searchField),
                        const SizedBox(width: 12),
                        filterControls,
                      ],
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      searchField,
                      const SizedBox(height: 10),
                      filterControls,
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                const Icon(
                  Icons.groups_outlined,
                  size: 19,
                  color: AppColors.primary,
                ),
                const SizedBox(width: 8),
                const Text(
                  'Employee Records',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(width: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.primarySoft,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: AppColors.primaryBorder),
                  ),
                  child: Text(
                    '${filtered.length} ${filtered.length == 1 ? 'Member' : 'Members'}',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primary,
                    ),
                  ),
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'Refresh Records',
                  onPressed: _fetchUsers,
                  icon: const Icon(
                    Icons.refresh,
                    size: 19,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 48),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: AppColors.danger.withValues(alpha: 0.4),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline, color: AppColors.danger),
                    const SizedBox(width: 12),
                    Expanded(child: Text(_error!)),
                    OutlinedButton(
                      onPressed: _fetchUsers,
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              )
            else if (filtered.isEmpty)
              Container(
                padding: const EdgeInsets.all(36),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppColors.border),
                ),
                child: const Column(
                  children: [
                    Icon(
                      Icons.people_outline,
                      size: 38,
                      color: AppColors.textSecondary,
                    ),
                    SizedBox(height: 10),
                    Text(
                      'No matching employees found',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              )
            else
              LayoutBuilder(
                builder: (context, constraints) {
                  final useCards = _gridView || constraints.maxWidth < 900;
                  if (useCards) {
                    return Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: filtered.map((u) {
                        final cardWidth = constraints.maxWidth >= 680
                            ? (constraints.maxWidth - 12) / 2
                            : constraints.maxWidth;
                        return SizedBox(
                          width: cardWidth,
                          child: _EmployeeCard(
                            user: u,
                            currentUserEmail: session.email,
                            joinedLabel: _formatJoined(u['created_at']),
                            onView: () => _openViewUserDialog(u),
                            onEdit: () => _openUserDialog(existing: u),
                            onResend: () => _resendInvite(u),
                            onDelete: () => _deleteUser(u),
                          ),
                        );
                      }).toList(),
                    );
                  }

                  return Container(
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: AppColors.border, width: 1),
                    ),
                    child: Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 13,
                          ),
                          decoration: const BoxDecoration(
                            color: AppColors.canvas,
                            borderRadius: BorderRadius.vertical(
                              top: Radius.circular(15),
                            ),
                          ),
                          child: const Row(
                            children: [
                              Expanded(
                                flex: 2,
                                child: _TableHeader('EMP ID / USER ID'),
                              ),
                              Expanded(
                                flex: 3,
                                child: _TableHeader('USER DETAILS'),
                              ),
                              Expanded(
                                flex: 2,
                                child: _TableHeader('DEPARTMENT'),
                              ),
                              Expanded(flex: 2, child: _TableHeader('ROLE(S)')),
                              Expanded(flex: 2, child: _TableHeader('STATUS')),
                              Expanded(flex: 2, child: _TableHeader('JOINED')),
                              SizedBox(
                                width: 156,
                                child: _TableHeader('ACTIONS'),
                              ),
                            ],
                          ),
                        ),
                        const Divider(height: 1),
                        for (var i = 0; i < filtered.length; i++) ...[
                          if (i > 0) const Divider(height: 1),
                          _EmployeeTableRow(
                            user: filtered[i],
                            currentUserEmail: session.email,
                            joinedLabel: _formatJoined(
                              filtered[i]['created_at'],
                            ),
                            onView: () => _openViewUserDialog(filtered[i]),
                            onEdit: () =>
                                _openUserDialog(existing: filtered[i]),
                            onResend: () => _resendInvite(filtered[i]),
                            onDelete: () => _deleteUser(filtered[i]),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}

class _HeaderBannerCard extends StatelessWidget {
  const _HeaderBannerCard({
    required this.onPermissions,
    required this.onAddEmployee,
  });

  final VoidCallback onPermissions;
  final VoidCallback onAddEmployee;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border, width: 1),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isCompact = constraints.maxWidth < 680;
          final titleBlock = Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: AppColors.primarySoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.people_outline,
                  color: AppColors.primary,
                  size: 22,
                ),
              ),
              const SizedBox(width: 14),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'User Management',
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Manage team members, employee credentials, roles, and department permissions.',
                      style: TextStyle(
                        fontSize: 13,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );

          final actions = Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: onPermissions,
                icon: const Icon(
                  Icons.verified_user_outlined,
                  size: 16,
                  color: AppColors.primary,
                ),
                label: const Text('Permissions'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.primary,
                  side: const BorderSide(color: AppColors.border, width: 1),
                ),
              ),
              ElevatedButton.icon(
                onPressed: onAddEmployee,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Add Employee'),
              ),
            ],
          );

          if (isCompact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [titleBlock, const SizedBox(height: 14), actions],
            );
          }

          return Row(
            children: [
              Expanded(child: titleBlock),
              const SizedBox(width: 16),
              actions,
            ],
          );
        },
      ),
    );
  }
}

class _KpiMetric {
  const _KpiMetric({
    required this.label,
    required this.value,
    required this.pill,
    required this.icon,
    required this.accentColor,
    required this.softColor,
  });

  final String label;
  final String value;
  final String pill;
  final IconData icon;
  final Color accentColor;
  final Color softColor;
}

class _KpiAccentCard extends StatelessWidget {
  const _KpiAccentCard({required this.metric});

  final _KpiMetric metric;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          children: [
            Container(width: 3.5, color: metric.accentColor),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 14,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: metric.softColor,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        metric.icon,
                        color: metric.accentColor,
                        size: 19,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            metric.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppColors.textSecondary,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            metric.value,
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: metric.softColor,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        metric.pill,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: metric.accentColor,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CompactFilterDropdown extends StatelessWidget {
  const _CompactFilterDropdown({
    required this.value,
    required this.width,
    required this.items,
    required this.onChanged,
  });

  final String value;
  final double width;
  final Map<String, String> items;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: DropdownButtonFormField<String>(
        initialValue: value,
        isDense: true,
        isExpanded: true,
        style: const TextStyle(fontSize: 12.5, color: AppColors.textPrimary),
        decoration: InputDecoration(
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 11,
            vertical: 9,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: AppColors.border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: AppColors.border),
          ),
        ),
        items: items.entries
            .map(
              (e) => DropdownMenuItem<String>(
                value: e.key,
                child: Text(e.value, overflow: TextOverflow.ellipsis),
              ),
            )
            .toList(),
        onChanged: (v) {
          if (v != null) onChanged(v);
        },
      ),
    );
  }
}

class _TableHeader extends StatelessWidget {
  const _TableHeader(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.4,
        color: AppColors.textSecondary,
      ),
    );
  }
}

class _EmployeeTableRow extends StatelessWidget {
  const _EmployeeTableRow({
    required this.user,
    required this.currentUserEmail,
    required this.joinedLabel,
    required this.onView,
    required this.onEdit,
    required this.onResend,
    required this.onDelete,
  });

  final Map<String, dynamic> user;
  final String? currentUserEmail;
  final String joinedLabel;
  final VoidCallback onView;
  final VoidCallback onEdit;
  final VoidCallback onResend;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final name = (user['full_name'] ?? 'Unnamed').toString();
    final email = (user['email'] ?? '').toString();
    final empId = (user['emp_id'] ?? 'EMP-${user['id'] ?? '000'}').toString();
    final role = (user['role'] ?? 'QA Member').toString();
    final dept = (user['department'] ?? '—').toString();
    final status = (user['status'] ?? 'Active').toString();
    final isProtected =
        email.toLowerCase() == 'admin@gmail.com' ||
        email.toLowerCase() == (currentUserEmail ?? '').toLowerCase();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
      child: Row(
        children: [
          Expanded(
            flex: 2,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: AppColors.canvas,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.border),
                ),
                child: Text(
                  empId,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            flex: 3,
            child: Row(
              children: [
                CircleAvatar(
                  radius: 17,
                  backgroundColor: AppColors.success,
                  child: Text(
                    name.isNotEmpty ? name[0].toUpperCase() : 'U',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      Text(
                        email,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            flex: 2,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.canvas,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.apartment_outlined,
                      size: 13,
                      color: AppColors.textSecondary,
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        dept,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            flex: 2,
            child: Align(
              alignment: Alignment.centerLeft,
              child: StatusBadge(label: role, tone: BadgeTone.primary),
            ),
          ),
          Expanded(
            flex: 2,
            child: Align(
              alignment: Alignment.centerLeft,
              child: StatusBadge(
                label: '• $status',
                tone: status == 'Active' ? BadgeTone.success : BadgeTone.danger,
              ),
            ),
          ),
          Expanded(
            flex: 2,
            child: Row(
              children: [
                const Icon(
                  Icons.calendar_today_outlined,
                  size: 13,
                  color: AppColors.textSecondary,
                ),
                const SizedBox(width: 5),
                Text(
                  joinedLabel,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            width: 156,
            child: Row(
              children: [
                _SquareActionIcon(
                  tooltip: 'View Details',
                  icon: Icons.visibility_outlined,
                  onTap: onView,
                ),
                const SizedBox(width: 6),
                _SquareActionIcon(
                  tooltip: 'Resend Invite',
                  icon: Icons.mail_outline,
                  color: AppColors.primary,
                  onTap: onResend,
                ),
                const SizedBox(width: 6),
                _SquareActionIcon(
                  tooltip: 'Edit Employee',
                  icon: Icons.edit_outlined,
                  onTap: onEdit,
                ),
                const SizedBox(width: 6),
                _SquareActionIcon(
                  tooltip: isProtected
                      ? 'Protected Account'
                      : 'Delete Employee',
                  icon: isProtected ? Icons.lock_outline : Icons.delete_outline,
                  color: isProtected
                      ? AppColors.textPlaceholder
                      : AppColors.danger,
                  onTap: isProtected ? null : onDelete,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SquareActionIcon extends StatelessWidget {
  const _SquareActionIcon({
    required this.tooltip,
    required this.icon,
    this.color = AppColors.textSecondary,
    this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AppColors.border),
          ),
          child: Icon(icon, size: 16, color: color),
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          SizedBox(
            width: 110,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 12.5,
                color: AppColors.textSecondary,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmployeeCard extends StatelessWidget {
  const _EmployeeCard({
    required this.user,
    required this.currentUserEmail,
    required this.joinedLabel,
    required this.onView,
    required this.onEdit,
    required this.onResend,
    required this.onDelete,
  });

  final Map<String, dynamic> user;
  final String? currentUserEmail;
  final String joinedLabel;
  final VoidCallback onView;
  final VoidCallback onEdit;
  final VoidCallback onResend;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final name = (user['full_name'] ?? 'Unnamed').toString();
    final email = (user['email'] ?? '').toString();
    final empId = (user['emp_id'] ?? 'EMP-${user['id'] ?? '000'}').toString();
    final role = (user['role'] ?? 'QA Member').toString();
    final dept = (user['department'] ?? '—').toString();
    final status = (user['status'] ?? 'Active').toString();
    final isProtected =
        email.toLowerCase() == 'admin@gmail.com' ||
        email.toLowerCase() == (currentUserEmail ?? '').toLowerCase();

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: AppColors.success,
                child: Text(
                  name.isNotEmpty ? name[0].toUpperCase() : 'U',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      email,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              StatusBadge(
                label: '• $status',
                tone: status == 'Active' ? BadgeTone.success : BadgeTone.danger,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              StatusBadge(label: empId, tone: BadgeTone.neutral),
              StatusBadge(label: role, tone: BadgeTone.primary),
              StatusBadge(label: dept, tone: BadgeTone.neutral),
              StatusBadge(
                label: 'Joined: $joinedLabel',
                tone: BadgeTone.neutral,
              ),
            ],
          ),
          const Divider(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              _SquareActionIcon(
                tooltip: 'View',
                icon: Icons.visibility_outlined,
                onTap: onView,
              ),
              const SizedBox(width: 6),
              _SquareActionIcon(
                tooltip: 'Resend Invite',
                icon: Icons.mail_outline,
                color: AppColors.primary,
                onTap: onResend,
              ),
              const SizedBox(width: 6),
              _SquareActionIcon(
                tooltip: 'Edit',
                icon: Icons.edit_outlined,
                onTap: onEdit,
              ),
              const SizedBox(width: 6),
              _SquareActionIcon(
                tooltip: isProtected ? 'Protected Account' : 'Delete',
                icon: isProtected ? Icons.lock_outline : Icons.delete_outline,
                color: isProtected
                    ? AppColors.textPlaceholder
                    : AppColors.danger,
                onTap: isProtected ? null : onDelete,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
