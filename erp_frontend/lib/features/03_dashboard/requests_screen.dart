import 'dart:convert';
import 'package:flutter/material.dart';
import '../../core/network/api_client.dart';
import '../../core/network/session_manager.dart';
import '../../core/theme/theme_controller.dart';

class RequestsScreen extends StatefulWidget {
  final VoidCallback? onRequestUpdated;

  const RequestsScreen({super.key, this.onRequestUpdated});

  @override
  State<RequestsScreen> createState() => _RequestsScreenState();
}

class _RequestsScreenState extends State<RequestsScreen> {
  static const Color _em = Color(0xFF0F9D6E);
  static const Color _emT = Color(0xFFDFF3EA);
  static const Color _amber = Color(0xFFF0A021);
  static const Color _amberT = Color(0xFFFDF0D6);
  static const Color _red = Color(0xFFE5483B);
  static const Color _redT = Color(0xFFFDEBE8);
  static const Color _blue = Color(0xFF3B6EF5);
  static const Color _blueT = Color(0xFFEAF0FE);

  bool _loading = true;
  final String _kind = 'access'; // non-leave requests (Module Access & future ERP requests)
  List<Map<String, dynamic>> _requests = [];
  int? _currentUserId;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final session = await SessionManager.getUserSession();
    _currentUserId = int.tryParse(session['userId']?.toString() ?? '');
    await _fetchRequests();
  }

  Future<void> _fetchRequests() async {
    if (mounted) setState(() => _loading = true);
    try {
      final uri = Uri.parse(
        '${ApiClient.baseUrl}/hr/requests?scope=all&kind=$_kind&status=all',
      );
      final res = await ApiClient.get(uri);
      if (!mounted) return;
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        final data = decoded['data'] as Map<String, dynamic>? ?? {};
        setState(() {
          _requests = ((data['requests'] as List?) ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
          _loading = false;
        });
        return;
      }
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _handleAction(Map<String, dynamic> item, bool approve) async {
    final kind = (item['kind'] ?? 'leave').toString();
    final id = item['id'];
    final status = kind == 'leave'
        ? (approve ? 'APPROVED' : 'REJECTED')
        : (approve ? 'Approved' : 'Rejected');
    final url = kind == 'leave'
        ? '${ApiClient.baseUrl}/hr/leaves/$id/status'
        : '${ApiClient.baseUrl}/hr/access-requests/$id/status';

    try {
      final res = await ApiClient.put(
        Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'status': status,
          if (kind == 'leave' && _currentUserId != null)
            'approved_by': _currentUserId,
        }),
      );
      if (!mounted) return;
      final decoded = jsonDecode(res.body);
      if (res.statusCode == 200 && decoded['success'] == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              decoded['message']?.toString() ??
                  'Request ${status.toLowerCase()}',
            ),
            backgroundColor: approve ? _em : _red,
            behavior: SnackBarBehavior.floating,
          ),
        );
        widget.onRequestUpdated?.call();
        await _fetchRequests();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              decoded['message']?.toString() ?? 'Failed to update request',
            ),
            backgroundColor: _red,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: _red),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = ThemeController.isDarkMode.value;
    final bg = isDark ? const Color(0xFF0B1120) : const Color(0xFFF8FAF9);
    final card = isDark ? const Color(0xFF111827) : Colors.white;
    final border = isDark ? const Color(0xFF1F2937) : const Color(0xFFE5E7EB);
    final titleColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final subColor = isDark ? Colors.white70 : const Color(0xFF64748B);

    return Container(
      color: bg,
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Requests & Approvals',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: titleColor,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Module Access and general ERP approval requests (Leaves are in Staff Leaves)',
                    style: TextStyle(fontSize: 13, color: subColor),
                  ),
                ],
              ),
              IconButton(
                tooltip: 'Refresh',
                onPressed: _fetchRequests,
                icon: Icon(Icons.refresh_rounded, color: titleColor),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator(color: _em))
                : _requests.isEmpty
                    ? Center(
                        child: Text(
                          'No requests yet.',
                          style: TextStyle(color: subColor, fontSize: 14),
                        ),
                      )
                    : ListView.separated(
                        itemCount: _requests.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (context, index) => _buildRequestCard(
                          _requests[index],
                          card,
                          border,
                          titleColor,
                          subColor,
                          isDark,
                        ),
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildRequestCard(
    Map<String, dynamic> item,
    Color card,
    Color border,
    Color titleColor,
    Color subColor,
    bool isDark,
  ) {
    final kind = (item['kind'] ?? 'leave').toString();
    final isLeave = kind == 'leave';
    final status = (item['status'] ?? 'PENDING').toString().toUpperCase();
    final canApprove = item['can_approve'] == true && status == 'PENDING';
    final teamOnLeave = (item['team_on_leave_count'] as num?)?.toInt() ?? 0;
    final mgrName = item['reporting_manager_name']?.toString();

    Color badgeBg = _amberT;
    Color badgeFg = const Color(0xFFB87100);
    if (status == 'APPROVED') {
      badgeBg = _emT;
      badgeFg = _em;
    } else if (status == 'REJECTED') {
      badgeBg = _redT;
      badgeFg = _red;
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: isLeave ? _emT : _blueT,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              isLeave ? Icons.event_note_outlined : Icons.lock_open_rounded,
              color: isLeave ? _em : _blue,
              size: 20,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '${item['employee_name'] ?? 'Employee'}${(item['emp_code'] ?? '').toString().isNotEmpty ? ' (${item['emp_code']})' : ''}',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 14.5,
                        color: titleColor,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: isLeave ? _emT : _blueT,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        item['title']?.toString() ?? '',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: isLeave ? _em : _blue,
                        ),
                      ),
                    ),
                    if (mgrName != null && mgrName.isNotEmpty)
                      Text(
                        'Manager: $mgrName',
                        style: TextStyle(fontSize: 11.5, color: subColor),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  item['subtitle']?.toString() ?? '',
                  style: TextStyle(fontSize: 13, color: subColor),
                ),
                if ((item['reason'] ?? '').toString().trim().isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Reason: ${item['reason']}',
                    style: TextStyle(fontSize: 12.5, color: subColor),
                  ),
                ],
                if (isLeave && teamOnLeave > 0) ...[
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: _amberT,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '$teamOnLeave other team member(s) already on approved leave on these dates',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFFB87100),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: badgeBg,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  status,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: badgeFg,
                  ),
                ),
              ),
              if (canApprove) ...[
                const SizedBox(height: 10),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    OutlinedButton(
                      onPressed: () => _handleAction(item, false),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _red,
                        side: const BorderSide(color: _red),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      ),
                      child: const Text('Reject', style: TextStyle(fontSize: 12)),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: () => _handleAction(item, true),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _em,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      ),
                      child: const Text('Approve', style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
