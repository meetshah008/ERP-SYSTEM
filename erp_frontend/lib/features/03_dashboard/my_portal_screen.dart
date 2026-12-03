import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../core/network/api_client.dart';

class MyPortalScreen extends StatefulWidget {
  final String displayName;
  final String email;
  final String roleLabel;
  final String designation;
  final String companyName;
  final Map<String, dynamic>? initialProfile;
  final VoidCallback onSignOut;

  const MyPortalScreen({
    super.key,
    required this.displayName,
    required this.email,
    required this.roleLabel,
    required this.designation,
    required this.companyName,
    this.initialProfile,
    required this.onSignOut,
  });

  @override
  State<MyPortalScreen> createState() => _MyPortalScreenState();
}

class _MyPortalScreenState extends State<MyPortalScreen> {
  // Design tokens matching the My Portal Bento spec
  static const Color _bg = Color(0xFFFFFFFF);
  static const Color _card = Color(0xFFFFFFFF);
  static const Color _ink = Color(0xFF101714);
  static const Color _muted = Color(0xFF6F7A73);
  static const Color _line = Color(0xFFE8EAE4);
  static const Color _soft = Color(0xFFF1F3EE);
  static const Color _em = Color(0xFF0F9D6E);
  static const Color _emT = Color(0xFFDFF3EA);
  static const Color _lime = Color(0xFFDCF58A);
  static const Color _amber = Color(0xFFF0A021);
  static const Color _amberT = Color(0xFFFDF0D6);
  static const Color _red = Color(0xFFE5483B);
  static const Color _redT = Color(0xFFFDEBE8);
  static const Color _blue = Color(0xFF3B6EF5);
  static const Color _violet = Color(0xFF7A5AF0);
  static const Color _violetT = Color(0xFFEFEBFD);

  static const List<Map<String, dynamic>> _modules = [
    {'key': 'hr_employees', 'label': 'HR and employees', 'icon': Icons.people_outline_rounded},
    {'key': 'projects_tasks', 'label': 'Projects and tasks', 'icon': Icons.check_box_outlined},
    {'key': 'inventory_stock', 'label': 'Inventory and stock', 'icon': Icons.inventory_2_outlined},
    {'key': 'manufacturing_bom', 'label': 'Manufacturing and BOM', 'icon': Icons.factory_outlined},
    {'key': 'accounts_finance', 'label': 'Accounts and finance', 'icon': Icons.account_balance_wallet_outlined},
  ];

  static const List<Map<String, dynamic>> _durations = [
    {'days': 7, 'label': '7 days'},
    {'days': 15, 'label': '15 days'},
    {'days': 30, 'label': '30 days'},
    {'days': 0, 'label': 'Permanent'},
  ];

  bool _loading = true;
  bool _submitting = false;
  int _selectedModuleIndex = -1;
  int _selectedDurationDays = 7;
  final TextEditingController _whyController = TextEditingController();

  Map<String, dynamic> _leaveBalance = {
    'casual_left': 12,
    'casual_total': 14,
    'sick_left': 8,
    'sick_total': 10,
    'paid_left': 15,
    'paid_total': 15,
    'unpaid_taken': 0,
    'unpaid_limit': 10,
  };

  Map<String, dynamic> _work = {
    'tasks_completed': 0,
    'tasks_total': 0,
    'tasks_in_progress': 0,
    'tasks_overdue': 0,
    'projects_completed': 0,
    'projects_total': 0,
  };

  List<Map<String, dynamic>> _requests = [];

  @override
  void initState() {
    super.initState();
    _seedInitialProfile();
    _fetchPortalData();
  }

  @override
  void dispose() {
    _whyController.dispose();
    super.dispose();
  }

  void _seedInitialProfile() {
    final p = widget.initialProfile;
    if (p == null) return;
    final casual = int.tryParse(p['leave_balance_casual']?.toString() ?? '') ?? 12;
    final sick = int.tryParse(p['leave_balance_sick']?.toString() ?? '') ?? 8;
    final paid = int.tryParse(p['leave_balance_paid']?.toString() ?? '') ?? 15;
    final unpaidLimit = int.tryParse(p['unpaid_leave_limit']?.toString() ?? '') ?? 10;
    _leaveBalance = {
      'casual_left': casual,
      'casual_total': math.max(14, casual),
      'sick_left': sick,
      'sick_total': math.max(10, sick),
      'paid_left': paid,
      'paid_total': math.max(15, paid),
      'unpaid_taken': 0,
      'unpaid_limit': unpaidLimit,
    };
  }

  Future<void> _fetchPortalData() async {
    try {
      final res = await ApiClient.get(Uri.parse('${ApiClient.baseUrl}/hr/my-portal'));
      if (!mounted) return;
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        final data = decoded['data'] as Map<String, dynamic>?;
        if (data != null) {
          setState(() {
            if (data['leave_balance'] is Map) {
              _leaveBalance = Map<String, dynamic>.from(data['leave_balance']);
            }
            if (data['work'] is Map) {
              _work = Map<String, dynamic>.from(data['work']);
            }
            if (data['requests'] is List) {
              _requests = (data['requests'] as List)
                  .map((e) => Map<String, dynamic>.from(e as Map))
                  .toList();
            }
            _loading = false;
          });
          return;
        }
      }
    } catch (_) {}
    if (mounted) {
      setState(() => _loading = false);
    }
  }

  Future<void> _submitAccessRequest() async {
    if (_selectedModuleIndex < 0 || _submitting) return;
    final mod = _modules[_selectedModuleIndex];
    setState(() => _submitting = true);

    try {
      final res = await ApiClient.post(
        Uri.parse('${ApiClient.baseUrl}/hr/access-requests'),
        body: jsonEncode({
          'module_key': mod['key'],
          'module_label': mod['label'],
          'duration_days': _selectedDurationDays,
          'reason': _whyController.text.trim(),
        }),
      );

      if (!mounted) return;
      if (res.statusCode == 200 || res.statusCode == 201) {
        final decoded = jsonDecode(res.body);
        final created = decoded['data'];
        setState(() {
          if (created is Map) {
            _requests.insert(0, Map<String, dynamic>.from(created));
          }
          _selectedModuleIndex = -1;
          _selectedDurationDays = 7;
          _whyController.clear();
          _submitting = false;
        });
        _showPillToast('Request sent to admin');
        return;
      }
    } catch (_) {}

    if (mounted) {
      setState(() => _submitting = false);
      _showPillToast('Could not send request. Please try again.');
    }
  }

  void _showPillToast(String message) {
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
        ),
        backgroundColor: _ink,
        behavior: SnackBarBehavior.floating,
        shape: const StadiumBorder(),
        margin: const EdgeInsets.symmetric(horizontal: 40, vertical: 20),
        duration: const Duration(milliseconds: 2400),
      ),
    );
  }

  String _formatUntilDate(int days) {
    final target = DateTime.now().add(Duration(days: days));
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    return '${target.day} ${months[target.month - 1]} ${target.year}';
  }

  String _formatShortDate(dynamic raw) {
    if (raw == null) return 'Sent today';
    final dt = DateTime.tryParse(raw.toString())?.toLocal();
    if (dt == null) return 'Sent recently';
    final now = DateTime.now();
    if (dt.year == now.year && dt.month == now.month && dt.day == now.day) {
      return 'Sent today';
    }
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    return 'Sent ${dt.day} ${months[dt.month - 1]}';
  }

  IconData _iconForModuleKey(String key) {
    for (final m in _modules) {
      if (m['key'] == key) return m['icon'] as IconData;
    }
    return Icons.lock_outline_rounded;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: _bg,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1180),
          child: Padding(
            padding: const EdgeInsets.only(bottom: 36),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 900;
                final mobile = constraints.maxWidth < 620;

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildHeroCard(mobile),
                    const SizedBox(height: 16),
                    if (wide)
                      IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(flex: 8, child: _buildLeaveBalanceCard(mobile)),
                            const SizedBox(width: 16),
                            Expanded(flex: 4, child: _buildMyWorkCard()),
                          ],
                        ),
                      )
                    else ...[
                      _buildLeaveBalanceCard(mobile),
                      const SizedBox(height: 16),
                      _buildMyWorkCard(),
                    ],
                    const SizedBox(height: 16),
                    if (wide)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 7, child: _buildRequestAccessCard(mobile)),
                          const SizedBox(width: 16),
                          Expanded(flex: 5, child: _buildMyRequestsCard()),
                        ],
                      )
                    else ...[
                      _buildRequestAccessCard(mobile),
                      const SizedBox(height: 16),
                      _buildMyRequestsCard(),
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _bentoCard({required Widget child, EdgeInsets? padding}) {
    return Container(
      padding: padding ?? const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: _card,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: _line),
        boxShadow: const [
          BoxShadow(color: Color(0x0A101714), blurRadius: 2, offset: Offset(0, 1)),
          BoxShadow(color: Color(0x0D101714), blurRadius: 28, offset: Offset(0, 8)),
        ],
      ),
      child: child,
    );
  }

  Widget _buildHeroCard(bool mobile) {
    final name = widget.displayName.trim().isNotEmpty ? widget.displayName.trim() : 'Employee';
    final initial = name[0].toUpperCase();

    final avatar = Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          width: 76,
          height: 76,
          decoration: const BoxDecoration(color: _em, shape: BoxShape.circle),
          alignment: Alignment.center,
          child: Text(
            initial,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 30,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        Positioned(
          right: 2,
          bottom: 4,
          child: Container(
            width: 16,
            height: 16,
            decoration: BoxDecoration(
              color: const Color(0xFF43D68F),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 3),
            ),
          ),
        ),
      ],
    );

    final identity = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          name,
          style: TextStyle(
            color: _ink,
            fontSize: mobile ? 23 : 28,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.6,
            height: 1.15,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          widget.email,
          style: const TextStyle(color: _muted, fontSize: 13, fontWeight: FontWeight.w500),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            _chip(widget.designation, _violetT, _violet),
            _chip(widget.roleLabel, _lime, _ink),
          ],
        ),
      ],
    );

    final kvBoxes = Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        _kvBox('Company', widget.companyName),
        _kvBox('Designation', widget.designation),
      ],
    );

    final signOutBtn = OutlinedButton.icon(
      onPressed: widget.onSignOut,
      icon: const Icon(Icons.logout_rounded, size: 18, color: _red),
      label: const Text(
        'Sign out',
        style: TextStyle(color: _red, fontWeight: FontWeight.w700, fontSize: 13.5),
      ),
      style: OutlinedButton.styleFrom(
        backgroundColor: _card,
        side: const BorderSide(color: _line),
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
    );

    return _bentoCard(
      child: mobile
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    avatar,
                    const SizedBox(width: 16),
                    Expanded(child: identity),
                  ],
                ),
                const SizedBox(height: 16),
                kvBoxes,
                const SizedBox(height: 14),
                signOutBtn,
              ],
            )
          : Row(
              children: [
                avatar,
                const SizedBox(width: 20),
                Expanded(child: identity),
                const SizedBox(width: 16),
                kvBoxes,
                const SizedBox(width: 16),
                signOutBtn,
              ],
            ),
    );
  }

  Widget _chip(String text, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Text(
        text,
        style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w700),
      ),
    );
  }

  Widget _kvBox(String label, String value) {
    return Container(
      constraints: const BoxConstraints(minWidth: 124),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: _soft,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(color: _muted, fontSize: 12)),
          const SizedBox(height: 2),
          Text(
            value,
            style: const TextStyle(color: _ink, fontSize: 14, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }

  Widget _buildLeaveBalanceCard(bool mobile) {
    final year = DateTime.now().year.toString();
    final rings = [
      {
        'label': 'Casual leave',
        'val': _leaveBalance['casual_left'] ?? 12,
        'max': _leaveBalance['casual_total'] ?? 14,
        'color': _blue,
        'sub': 'of ${_leaveBalance['casual_total'] ?? 14} days left',
      },
      {
        'label': 'Sick leave',
        'val': _leaveBalance['sick_left'] ?? 8,
        'max': _leaveBalance['sick_total'] ?? 10,
        'color': _amber,
        'sub': 'of ${_leaveBalance['sick_total'] ?? 10} days left',
      },
      {
        'label': 'Paid / annual',
        'val': _leaveBalance['paid_left'] ?? 15,
        'max': _leaveBalance['paid_total'] ?? 15,
        'color': _em,
        'sub': 'of ${_leaveBalance['paid_total'] ?? 15} days left',
      },
      {
        'label': 'Unpaid taken',
        'val': _leaveBalance['unpaid_taken'] ?? 0,
        'max': _leaveBalance['unpaid_limit'] ?? 10,
        'color': _red,
        'sub': 'of ${_leaveBalance['unpaid_limit'] ?? 10} allowed',
      },
    ];

    return _bentoCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('My leave balance', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: _ink)),
                  SizedBox(height: 2),
                  Text('Days left this year', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: _muted)),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(color: _lime, borderRadius: BorderRadius.circular(999)),
                child: Text(year, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _ink)),
              ),
            ],
          ),
          const SizedBox(height: 18),
          if (mobile)
            Column(
              children: [
                Row(
                  children: [
                    Expanded(child: _ringTile(rings[0])),
                    const SizedBox(width: 12),
                    Expanded(child: _ringTile(rings[1])),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(child: _ringTile(rings[2])),
                    const SizedBox(width: 12),
                    Expanded(child: _ringTile(rings[3])),
                  ],
                ),
              ],
            )
          else
            Row(
              children: [
                for (int i = 0; i < rings.length; i++) ...[
                  if (i > 0) const SizedBox(width: 12),
                  Expanded(child: _ringTile(rings[i])),
                ],
              ],
            ),
        ],
      ),
    );
  }

  Widget _ringTile(Map<String, dynamic> item) {
    final val = (item['val'] as num).toInt();
    final max = math.max(1, (item['max'] as num).toInt());
    final progress = (val / max).clamp(0.0, 1.0);
    final color = item['color'] as Color;

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
      decoration: BoxDecoration(
        color: _soft,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        children: [
          SizedBox(
            width: 92,
            height: 92,
            child: CustomPaint(
              painter: _RingPainter(progress: progress, color: color),
              child: Center(
                child: Text(
                  '$val',
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    color: _ink,
                    letterSpacing: -0.6,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            item['label'] as String,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: _ink),
          ),
          const SizedBox(height: 2),
          Text(
            item['sub'] as String,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, color: _muted),
          ),
        ],
      ),
    );
  }

  Widget _buildMyWorkCard() {
    final tasksDone = (_work['tasks_completed'] as num?)?.toInt() ?? 0;
    final tasksTotal = (_work['tasks_total'] as num?)?.toInt() ?? 0;
    final projDone = (_work['projects_completed'] as num?)?.toInt() ?? 0;
    final projTotal = (_work['projects_total'] as num?)?.toInt() ?? 0;
    final inProgress = (_work['tasks_in_progress'] as num?)?.toInt() ?? 0;
    final overdue = (_work['tasks_overdue'] as num?)?.toInt() ?? 0;

    return _bentoCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('My work', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: _ink)),
              SizedBox(height: 2),
              Text('Completed so far', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: _muted)),
            ],
          ),
          const SizedBox(height: 18),
          _workProgressBar('Tasks completed', tasksDone, tasksTotal, _em),
          const SizedBox(height: 18),
          _workProgressBar('Projects completed', projDone, projTotal, _blue),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(child: _miniStat('$inProgress', 'In progress', _ink)),
              const SizedBox(width: 10),
              Expanded(child: _miniStat('$overdue', 'Overdue', _red)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _workProgressBar(String title, int done, int total, Color color) {
    final pct = total > 0 ? ((done / total) * 100).round().clamp(0, 100) : 0;
    final ratio = total > 0 ? (done / total).clamp(0.0, 1.0) : 0.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: _ink)),
            Text('$pct%', style: const TextStyle(color: _muted, fontWeight: FontWeight.w500, fontSize: 13)),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              '$done',
              style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800, letterSpacing: -0.8, color: _ink),
            ),
            const SizedBox(width: 6),
            Text('of $total', style: const TextStyle(color: _muted, fontSize: 13, fontWeight: FontWeight.w500)),
          ],
        ),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: LinearProgressIndicator(
            value: ratio,
            minHeight: 10,
            backgroundColor: _soft,
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
      ],
    );
  }

  Widget _miniStat(String value, String label, Color valueColor) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(color: _soft, borderRadius: BorderRadius.circular(14)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: valueColor)),
          const SizedBox(height: 2),
          Text(label, style: const TextStyle(fontSize: 12, color: _muted)),
        ],
      ),
    );
  }

  Widget _buildRequestAccessCard(bool mobile) {
    final cols = mobile ? 2 : 3;
    final rows = <List<int>>[];
    for (int i = 0; i < _modules.length; i += cols) {
      rows.add([
        for (int j = i; j < math.min(i + cols, _modules.length); j++) j,
      ]);
    }

    return _bentoCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Request module access', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: _ink)),
          const SizedBox(height: 2),
          const Text('Your request goes to the admin for approval', style: TextStyle(fontSize: 13, color: _muted)),
          const SizedBox(height: 18),
          const Text('1. Choose a module', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: _ink)),
          const SizedBox(height: 10),
          Column(
            children: [
              for (int r = 0; r < rows.length; r++) ...[
                if (r > 0) const SizedBox(height: 10),
                Row(
                  children: [
                    for (int c = 0; c < cols; c++) ...[
                      if (c > 0) const SizedBox(width: 10),
                      if (c < rows[r].length)
                        Expanded(child: _moduleTile(rows[r][c]))
                      else
                        const Expanded(child: SizedBox.shrink()),
                    ],
                  ],
                ),
              ],
            ],
          ),
          const SizedBox(height: 20),
          const Text('2. How long do you need it?', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: _ink)),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _durations.map((d) {
              final days = d['days'] as int;
              final selected = _selectedDurationDays == days;
              return InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: () => setState(() => _selectedDurationDays = days),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
                  decoration: BoxDecoration(
                    color: selected ? _ink : _soft,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    d['label'] as String,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13.5,
                      color: selected ? Colors.white : _ink,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Icon(Icons.access_time_rounded, size: 16, color: _muted),
              const SizedBox(width: 8),
              Expanded(
                child: _selectedDurationDays > 0
                    ? RichText(
                        text: TextSpan(
                          style: const TextStyle(fontSize: 13, color: _muted),
                          children: [
                            const TextSpan(text: 'Access will end on '),
                            TextSpan(
                              text: _formatUntilDate(_selectedDurationDays),
                              style: const TextStyle(color: _ink, fontWeight: FontWeight.w700),
                            ),
                            const TextSpan(text: ' after approval'),
                          ],
                        ),
                      )
                    : const Text(
                        'Access stays active until the admin removes it',
                        style: TextStyle(fontSize: 13, color: _muted),
                      ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          RichText(
            text: const TextSpan(
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: _ink),
              children: [
                TextSpan(text: '3. Why do you need it? '),
                TextSpan(text: '(optional)', style: TextStyle(color: _muted, fontWeight: FontWeight.w500, fontSize: 13)),
              ],
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _whyController,
            minLines: 3,
            maxLines: 4,
            style: const TextStyle(fontSize: 13.5, color: _ink),
            decoration: InputDecoration(
              hintText: 'Example: I need to check stock levels for the month-end report',
              hintStyle: const TextStyle(color: _muted, fontSize: 13),
              filled: true,
              fillColor: _card,
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: const BorderSide(color: _line),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: const BorderSide(color: _em, width: 1.5),
              ),
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: (_selectedModuleIndex < 0 || _submitting) ? null : _submitAccessRequest,
              icon: _submitting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.send_rounded, size: 17),
              label: Text(
                _submitting ? 'Sending...' : 'Send request to admin',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: _ink,
                foregroundColor: Colors.white,
                disabledBackgroundColor: const Color(0xFFC7CCC8),
                disabledForegroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: const StadiumBorder(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _moduleTile(int index) {
    final m = _modules[index];
    final selected = _selectedModuleIndex == index;
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: () => setState(() => _selectedModuleIndex = index),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: selected ? _lime : _soft,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: selected ? _ink : Colors.transparent,
            width: 2,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(m['icon'] as IconData, size: 18, color: _ink),
            ),
            const SizedBox(height: 10),
            Text(
              m['label'] as String,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 13,
                color: _ink,
                height: 1.25,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMyRequestsCard() {
    return _bentoCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('My requests', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: _ink)),
          const SizedBox(height: 2),
          const Text('Status of your access requests', style: TextStyle(fontSize: 13, color: _muted)),
          const SizedBox(height: 18),
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Center(child: CircularProgressIndicator(color: _em)),
            )
          else if (_requests.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
              decoration: BoxDecoration(
                color: _soft,
                borderRadius: BorderRadius.circular(18),
              ),
              child: const Column(
                children: [
                  Icon(Icons.inbox_outlined, size: 28, color: _muted),
                  SizedBox(height: 8),
                  Text(
                    'No access requests yet',
                    style: TextStyle(fontWeight: FontWeight.w700, color: _ink, fontSize: 13.5),
                  ),
                  SizedBox(height: 2),
                  Text(
                    'Select a module on the left to request access',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: _muted, fontSize: 12),
                  ),
                ],
              ),
            )
          else
            Column(
              children: [
                for (int i = 0; i < _requests.length; i++) ...[
                  if (i > 0) const SizedBox(height: 12),
                  _requestRow(_requests[i]),
                ],
              ],
            ),
        ],
      ),
    );
  }

  Widget _requestRow(Map<String, dynamic> req) {
    final label = (req['module_label'] ?? req['module_key'] ?? 'Module').toString();
    final key = (req['module_key'] ?? '').toString();
    final durDays = int.tryParse(req['duration_days']?.toString() ?? '7') ?? 7;
    final durLabel = durDays > 0 ? '$durDays days' : 'Permanent';
    final dateLabel = _formatShortDate(req['created_at']);
    final status = (req['status'] ?? 'Pending').toString();

    Color badgeBg = _amberT;
    Color badgeFg = const Color(0xFFB87100);
    if (status.toLowerCase() == 'approved') {
      badgeBg = _emT;
      badgeFg = _em;
    } else if (status.toLowerCase() == 'rejected') {
      badgeBg = _redT;
      badgeFg = _red;
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _soft,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(_iconForModuleKey(key), size: 19, color: _ink),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: _ink),
                ),
                const SizedBox(height: 2),
                Text(
                  '$durLabel · $dateLabel',
                  style: const TextStyle(color: _muted, fontSize: 12),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(color: badgeBg, borderRadius: BorderRadius.circular(999)),
            child: Text(
              status,
              style: TextStyle(color: badgeFg, fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double progress;
  final Color color;

  _RingPainter({required this.progress, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    const strokeWidth = 10.0;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;

    final trackPaint = Paint()
      ..color = const Color(0xFFE6E9E3)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;

    final arcPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    canvas.drawCircle(center, radius, trackPaint);
    if (progress > 0) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        2 * math.pi * progress,
        false,
        arcPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter oldDelegate) {
    return oldDelegate.progress != progress || oldDelegate.color != color;
  }
}
