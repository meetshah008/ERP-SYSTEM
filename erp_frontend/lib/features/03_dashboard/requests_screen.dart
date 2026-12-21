import 'dart:convert';
import 'package:flutter/material.dart';
import '../../core/network/api_client.dart';
import '../../core/network/session_manager.dart';
import '../../core/theme/theme_controller.dart';
import '../06_finance/expense_claims/expense_claims_shared.dart';

class RequestsScreen extends StatefulWidget {
  final VoidCallback? onRequestUpdated;

  const RequestsScreen({super.key, this.onRequestUpdated});

  @override
  State<RequestsScreen> createState() => _RequestsScreenState();
}

class _RequestsScreenState extends State<RequestsScreen> {
  static const Color _em = Color(0xFF0F9D6E);
  static const Color _emT = Color(0xFFDFF3EA);
  // static const Color _amber = Color(0xFFF0A021); // unused after leave move
  static const Color _amberT = Color(0xFFFDF0D6);
  static const Color _red = Color(0xFFE5483B);
  static const Color _redT = Color(0xFFFDEBE8);
  static const Color _blue = Color(0xFF3B6EF5);
  static const Color _blueT = Color(0xFFEAF0FE);

  bool _loading = true;
  String _kind = 'access'; // 'access' | 'expense_claims'
  List<Map<String, dynamic>> _requests = [];
  List<Map<String, dynamic>> _expenseClaims = [];
  bool _canApproveClaims = false;
  int? _currentUserId;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final session = await SessionManager.getUserSession();
    _currentUserId = int.tryParse(session['userId']?.toString() ?? '');
    // account module deactivated: purana role bypass & fallback check comment kiya hai
    // final role = (session['role'] ?? '').toString().toLowerCase();
    // _canApproveClaims = role == 'super admin' ||
    //     role == 'admin' ||
    //     await SessionManager.hasPermission('expense_claim_approve') ||
    //     await SessionManager.hasPermission('expense_claim_approve_all');
    _canApproveClaims =
        await SessionManager.hasPermission('expense_claim_approve') ||
        await SessionManager.hasPermission('expense_claim_approve_all');
    await _fetchRequests();

    // account module deactivated: Assigned Manager fallback check comment kiya hai
    // if (!_canApproveClaims) {
    //   try {
    //     final res = await ApiClient.get(
    //       Uri.parse('${ApiClient.apiHost}/api/expense-claims/pending'),
    //     );
    //     if (mounted && res.statusCode == 200) {
    //       final decoded = jsonDecode(res.body);
    //       final list = (decoded['data'] as List?) ?? [];
    //       if (list.isNotEmpty) {
    //         setState(() {
    //           _expenseClaims = list
    //               .map((e) => Map<String, dynamic>.from(e as Map))
    //               .toList();
    //           _canApproveClaims = true;
    //         });
    //       }
    //     }
    //   } catch (_) {}
    // }
  }

  Future<void> _fetchRequests() async {
    if (mounted) setState(() => _loading = true);
    try {
      if (_kind == 'expense_claims') {
        final res = await ApiClient.get(
          Uri.parse('${ApiClient.apiHost}/api/expense-claims/pending'),
        );
        if (!mounted) return;
        if (res.statusCode == 200) {
          final decoded = jsonDecode(res.body);
          setState(() {
            _expenseClaims = ((decoded['data'] as List?) ?? [])
                .map((e) => Map<String, dynamic>.from(e as Map))
                .toList();
            _loading = false;
          });
          return;
        }
        setState(() => _loading = false);
        return;
      }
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

  Future<void> _decideClaim(int claimId, String action) async {
    String reason = '';
    if (action == 'REJECT') {
      final ctrl = TextEditingController();
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Reject Expense Claim'),
          content: TextField(
            controller: ctrl,
            decoration: const InputDecoration(
              labelText: 'Reason *',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: _red, foregroundColor: Colors.white),
              onPressed: () {
                if (ctrl.text.trim().isEmpty) return;
                Navigator.pop(ctx, true);
              },
              child: const Text('Reject'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      reason = ctrl.text.trim();
    }

    try {
      final res = await ApiClient.post(
        Uri.parse('${ApiClient.apiHost}/api/expense-claims/$claimId/decision'),
        body: jsonEncode({
          'action': action,
          if (reason.isNotEmpty) 'reason': reason,
        }),
      );
      if (!mounted) return;
      final decoded = jsonDecode(res.body);
      if (res.statusCode == 200 && decoded['success'] == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(decoded['message']?.toString() ?? 'Claim updated'),
            backgroundColor: action == 'APPROVE' ? _em : _red,
          ),
        );
        widget.onRequestUpdated?.call();
        await _fetchRequests();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(decoded['message']?.toString() ?? 'Failed to update claim'),
            backgroundColor: _red,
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
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: const Text('Module Access'),
                selected: _kind == 'access',
                onSelected: (_) {
                  if (_kind != 'access') {
                    setState(() => _kind = 'access');
                    _fetchRequests();
                  }
                },
              ),
              ChoiceChip(
                label: const Text('Salary Slip'),
                selected: _kind == 'salary_slip',
                onSelected: (_) {
                  if (_kind != 'salary_slip') {
                    setState(() => _kind = 'salary_slip');
                    _fetchRequests();
                  }
                },
              ),
              if (_canApproveClaims)
                ChoiceChip(
                  label: const Text('Expense Claims'),
                  selected: _kind == 'expense_claims',
                  onSelected: (_) {
                    if (_kind != 'expense_claims') {
                      setState(() => _kind = 'expense_claims');
                      _fetchRequests();
                    }
                  },
                ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator(color: _em))
                : (_kind == 'expense_claims' ? _expenseClaims.isEmpty : _requests.isEmpty)
                    ? Center(
                        child: Text(
                          _kind == 'expense_claims' ? 'No pending expense claims.' : 'No requests yet.',
                          style: TextStyle(color: subColor, fontSize: 14),
                        ),
                      )
                    : ListView.separated(
                        itemCount: _kind == 'expense_claims' ? _expenseClaims.length : _requests.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (context, index) => _kind == 'expense_claims'
                            ? _buildClaimCard(_expenseClaims[index], card, border, titleColor, subColor)
                            : _buildRequestCard(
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

  Widget _buildClaimCard(
    Map<String, dynamic> c,
    Color card,
    Color border,
    Color titleColor,
    Color subColor,
  ) {
    final claimId = int.tryParse('${c['claim_id'] ?? ''}') ?? 0;
    final attName = (c['attachment_name'] ?? '').toString();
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
            decoration: BoxDecoration(color: _amberT, borderRadius: BorderRadius.circular(10)),
            child: const Icon(Icons.receipt_long_rounded, color: Color(0xFFB87100), size: 20),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${c['full_name'] ?? 'Employee'} (${c['emp_code'] ?? '-'}) · ₹${c['amount'] ?? 0}',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5, color: titleColor),
                ),
                const SizedBox(height: 4),
                Text(
                  '${c['category_name'] ?? ''} · ${c['expense_date'] ?? ''}',
                  style: TextStyle(fontSize: 12.5, color: subColor),
                ),
                const SizedBox(height: 4),
                Text('${c['description'] ?? ''}', style: TextStyle(fontSize: 13, color: titleColor))
              ],
            ),
          ),
          const SizedBox(width: 12),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (attName.isNotEmpty) ...[
                OutlinedButton.icon(
                  onPressed: () => viewExpenseClaimBill(context, claimId, attName),
                  icon: const Icon(Icons.attach_file_rounded, size: 16),
                  label: const Text('View Bill', style: TextStyle(fontSize: 12)),
               ),
               const SizedBox(width: 8),
              ],
              OutlinedButton(
                onPressed: () => _decideClaim(claimId, 'REJECT'),
                style: OutlinedButton.styleFrom(foregroundColor: _red, side: const BorderSide(color: _red)),
                child: const Text('Reject', style: TextStyle(fontSize: 12)),
              ),
              const SizedBox(width: 8),
              ElevatedButton(
                onPressed: () => _decideClaim(claimId, 'APPROVE'),
                style: ElevatedButton.styleFrom(backgroundColor: _em, foregroundColor: Colors.white, elevation: 0),
                child: const Text('Approve', style: TextStyle(fontSize: 12)),
              ),
            ],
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
    final kind = (item['kind'] ?? 'access').toString();
    final isLeave = kind == 'leave';
    final isSalarySlip = kind == 'salary_slip';
    final status = (item['status'] ?? 'PENDING').toString().toUpperCase();
    final canApprove = item['can_approve'] == true && status == 'PENDING';
    // Leave team overlap warning moved to Staff Leaves screen (unused here)
    // final teamOnLeave = (item['team_on_leave_count'] as num?)?.toInt() ?? 0;
    final mgrName = item['reporting_manager_name']?.toString();

    Color badgeBg = _amberT;
    Color badgeFg = const Color(0xFFB87100);
    if (status == 'APPROVED') {
      badgeBg = _emT;
      badgeFg = _em;
    } else if (status == 'REJECTED') {
      badgeBg = _redT;
      badgeFg = _red;
    } else if (status == 'REQUESTED') {
      badgeBg = _blueT;
      badgeFg = _blue;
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
              color: (isLeave || isSalarySlip) ? _emT : _blueT,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              isSalarySlip
                  ? Icons.receipt_long_rounded
                  : (isLeave ? Icons.event_note_outlined : Icons.lock_open_rounded),
              color: (isLeave || isSalarySlip) ? _em : _blue,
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
                /* Moved to Staff Leaves screen:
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
                */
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
