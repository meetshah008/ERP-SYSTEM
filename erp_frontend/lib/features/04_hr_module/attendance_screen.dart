import 'dart:convert';
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:http/http.dart' as http;
import '../../core/theme/theme_controller.dart';
import '../../core/widgets/botanical_background.dart';
import '../../core/network/session_manager.dart';
import 'biometric_import_screen.dart';
import '../../core/network/api_client.dart';

/// True when a punch value cannot be used for work-duration calculation.
bool isMissingAttendanceTime(dynamic value) {
  final text = value?.toString().trim() ?? '';
  if (text.isEmpty || text == '--' || text == '--:--') return true;
  if (text == '00:00' || text == '00:00:00') return true;
  return text.toLowerCase() == 'null';
}

/// Sundays are non-working days in the biometric dump. Those rows often carry
/// empty punch values, but they must not be reported as "Missing Data".
bool isSundayAttendanceRecord(dynamic record) {
  if (record is! Map) return false;
  final date = DateTime.tryParse(record['work_date']?.toString() ?? '');
  return date != null && date.weekday == DateTime.sunday;
}

bool hasMissingPunchTimes(dynamic record) {
  if (record is! Map) return false;
  if (isSundayAttendanceRecord(record)) return false;
  final status = (record['status'] ?? '').toString();
  // Absent, Weekly Off, On Leave, aur Holiday ko Missing Data mein count nahi karna
  if (status == 'Absent' ||
      status == 'Weekly Off' ||
      status == 'On Leave' ||
      status == 'Holiday') {
    return false;
  }
  return status == 'Missing' ||
      isMissingAttendanceTime(record['check_in_time']) ||
      isMissingAttendanceTime(record['check_out_time']);
}

int countRecordsWithMissingPunchTimes(Iterable<dynamic> records) {
  return records.where(hasMissingPunchTimes).length;
}

class AttendanceScreen extends StatefulWidget {
  const AttendanceScreen({super.key});

  @override
  State<AttendanceScreen> createState() => _AttendanceScreenState();
}

class _AttendanceScreenState extends State<AttendanceScreen> {
  bool _canImportExcel = false;
  bool _canOverride = false;
  bool _isLoading = true;
  List<dynamic> _attendanceRecords = [];
  List<dynamic> _filteredRecords = [];

  // Filter States
  String _searchQuery = '';
  int _selectedMonth = DateTime.now().month;
  int _selectedYear = DateTime.now().year;
  DateTimeRange? _customDateRange;

  final List<String> _monthNames = const [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December'
  ];

  @override
  void initState() {
    super.initState();
    _checkPermissions();
    _fetchAttendance();
  }

  Future<void> _checkPermissions() async {
    final allowedImport = await SessionManager.hasPermission('attendance_import_excel');
    final allowedOverride = await SessionManager.hasPermission('attendance_override');
    if (mounted) {
      setState(() {
        _canImportExcel = allowedImport;
        _canOverride = allowedOverride;
      });
    }
  }

  // 1. Backend se Attendance fetch karna (With Filters)
  Future<void> _fetchAttendance() async {
    setState(() => _isLoading = true);
    try {
      String url = '${ApiClient.apiHost}/api/hr/attendance?';
      if (_customDateRange != null) {
        final start = _customDateRange!.start.toIso8601String().split('T')[0];
        final end = _customDateRange!.end.toIso8601String().split('T')[0];
        url += 'start_date=$start&end_date=$end';
      } else {
        url += 'month=$_selectedMonth&year=$_selectedYear';
      }

      final res = await ApiClient.get(Uri.parse(url));
      if (!mounted) return;
      if (res.statusCode == 200) {
        final json = jsonDecode(res.body);
        if (json is Map && json['success'] == true) {
          final rawData = json['data'];
          _attendanceRecords = rawData is List ? rawData : [];
          _applySearchFilter();
          return;
        }
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('Attendance load failed: ${(json is Map ? json['message'] : null) ?? 'Unknown error'}')),
        );
      } else {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('Attendance load failed (HTTP ${res.statusCode}).')),
        );
      }
    } catch (e) {
      debugPrint('Error fetching attendance: $e');
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('Attendance load error: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _applySearchFilter() {
    if (!mounted) return;
    setState(() {
      if (_searchQuery.trim().isEmpty) {
        _filteredRecords = _attendanceRecords;
      } else {
        final q = _searchQuery.toLowerCase();
        _filteredRecords = _attendanceRecords.where((r) {
          final name = (r['full_name'] ?? '').toString().toLowerCase();
          final code = (r['emp_code'] ?? '').toString().toLowerCase();
          return name.contains(q) || code.contains(q);
        }).toList();
      }
    });
  }

// NAYA SMART AUTO-CALCULATOR CODE:
  String _formatWorkDuration(dynamic minutes, [String? inTime, String? outTime]) {
    final m = int.tryParse(minutes?.toString() ?? '0') ?? 0;
    if (m > 0) {
      final hours = m ~/ 60;
      final mins = m % 60;
      return '${hours}h ${mins}m';
    }

    // Agar database se minutes 0 ya negative aaye, toh In Time aur Out Time se khud calculate karega
    if (inTime != null && outTime != null && inTime != '--:--' && outTime != '--:--') {
      try {
        final inParts = inTime.split(':');
        final outParts = outTime.split(':');
        if (inParts.length >= 2 && outParts.length >= 2) {
          int inH = int.parse(inParts[0]);
          int inM = int.parse(inParts[1]);
          int outH = int.parse(outParts[0]);
          int outM = int.parse(outParts[1]);

          // Agar out time in time se chota hai (jaise 06:00 vs 09:00), toh out time shaam ka 6 PM (18:00) hai
          if (outH < inH && outH < 12) {
            outH += 12; // 6 + 12 = 18 (6:00 PM)
          }

          int diff = (outH * 60 + outM) - (inH * 60 + inM);
          if (diff > 0) {
            final hours = diff ~/ 60;
            final mins = diff % 60;
            return '${hours}h ${mins}m';
          }
        }
      } catch (_) {}
    }

    return '0h 0m';
  }

  // Helper to extract duration minutes from punch record
  int _getRecordWorkMinutes(dynamic r) {
    final m = int.tryParse(r['work_minutes']?.toString() ?? '0') ?? 0;
    if (m > 0) return m;

    final inTime = r['check_in_time']?.toString();
    final outTime = r['check_out_time']?.toString();
    if (inTime != null && outTime != null && inTime != '--:--' && outTime != '--:--') {
      try {
        final inParts = inTime.split(':');
        final outParts = outTime.split(':');
        if (inParts.length >= 2 && outParts.length >= 2) {
          int inH = int.parse(inParts[0]);
          int inM = int.parse(inParts[1]);
          int outH = int.parse(outParts[0]);
          int outM = int.parse(outParts[1]);

          if (outH < inH && outH < 12) {
            outH += 12;
          }

          int diff = (outH * 60 + outM) - (inH * 60 + inM);
          if (diff > 0) return diff;
        }
      } catch (_) {}
    }
    return 0;
  }

  // Monthly Grouped Summary per Employee (1 Row per Staff for Selected Period)
  List<Map<String, dynamic>> get _monthlyEmployeeSummaries {
    final Map<int, Map<String, dynamic>> grouped = {};

    for (final r in _filteredRecords) {
      final empId = r['employee_id'] as int? ?? 0;
      if (!grouped.containsKey(empId)) {
        grouped[empId] = {
          'employee_id': empId,
          'full_name': r['full_name'],
          'emp_code': r['emp_code'],
          'department_name': r['department_name'],
          'total_punches': 0,
          'present_count': 0,
          'late_count': 0,
          'half_day_count': 0,
          'absent_count': 0,
          'total_minutes': 0,
          'missing_data_count': 0,
          'paid_leave_days': int.tryParse('${r['paid_leave_days'] ?? 0}') ?? 0,
          'unpaid_leave_days': int.tryParse('${r['unpaid_leave_days'] ?? 0}') ?? 0,
        };
      }

      final emp = grouped[empId]!;
      emp['total_punches'] = (emp['total_punches'] as int) + 1;

      final status = (r['status'] ?? 'Present').toString();
      if (status == 'Present') {
        emp['present_count'] = (emp['present_count'] as int) + 1;
      } else if (status == 'Late') {
        emp['late_count'] = (emp['late_count'] as int) + 1;
      } else if (status == 'Half-Day') {
        emp['half_day_count'] = (emp['half_day_count'] as int) + 1;
      } else if (status == 'Absent') {
        emp['absent_count'] = (emp['absent_count'] as int) + 1;
      }

      emp['total_minutes'] = (emp['total_minutes'] as int) + _getRecordWorkMinutes(r);

      if (hasMissingPunchTimes(r)) {
        emp['missing_data_count'] = (emp['missing_data_count'] as int) + 1;
      }
    }

    return grouped.values.toList();
  }

  Future<void> _openBiometricImport() async {
    if (MediaQuery.sizeOf(context).width < 700) {
      await _pickAndUploadBiometricMobile();
      return;
    }

    final imported = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute<Map<String, dynamic>>(
        builder: (_) => const BiometricImportScreen(),
      ),
    );
    if (imported != null && mounted) {
      final month = int.tryParse('${imported['importedMonth'] ?? ''}');
      final year = int.tryParse('${imported['importedYear'] ?? ''}');
      if (month != null || year != null) {
        setState(() {
          if (month != null) _selectedMonth = month;
          if (year != null) _selectedYear = year;
          _customDateRange = null;
        });
      }
    }
    await _fetchAttendance();
  }

  Future<void> _pickAndUploadBiometricMobile() async {
    FilePickerResult? result;
    try {
      result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['xlsx', 'xls', 'csv'],
        withData: true,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text('File pick error: $e'),
          backgroundColor: Colors.redAccent,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    if (result == null || result.files.isEmpty || !mounted) return;
    final picked = result.files.first;
    final fileBytes = picked.bytes;
    if (fileBytes == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('Unable to read selected file bytes.'),
          backgroundColor: Colors.redAccent,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final outcome = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      builder: (_) {
        var started = false;
        return StatefulBuilder(
          builder: (ctx, _) {
            if (!started) {
              started = true;
              Future.microtask(() async {
                final res = await _uploadBiometricBytes(
                  bytes: fileBytes,
                  fileName: picked.name,
                );
                if (ctx.mounted) {
                  Navigator.of(ctx).pop(res);
                }
              });
            }

            final isDark = ThemeController.isDarkMode.value;
            final sheetBg = isDark ? const Color(0xFF0F172A) : Colors.white;
            final titleColor = isDark ? Colors.white : const Color(0xFF0F172A);
            final subColor = isDark ? Colors.white60 : const Color(0xFF64748B);

            return Container(
              margin: const EdgeInsets.fromLTRB(12, 0, 12, 16),
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
              decoration: BoxDecoration(
                color: sheetBg,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.12)
                      : const Color(0xFFE2E8F0),
                ),
              ),
              child: Row(
                children: [
                  const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.6,
                      color: Color(0xFF059669),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Uploading biometric dump...',
                          style: TextStyle(
                            color: titleColor,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          picked.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: subColor, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );

    if (!mounted || outcome == null) return;

    if (outcome['ok'] == true) {
      final month = outcome['importedMonth'] as int?;
      final year = outcome['importedYear'] as int?;
      if (month != null || year != null) {
        setState(() {
          if (month != null) _selectedMonth = month;
          if (year != null) _selectedYear = year;
          _customDateRange = null;
        });
      }
      await _fetchAttendance();
      if (!mounted) return;
      final synced = outcome['synced'] as int? ?? 0;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(outcome['message'] as String),
          backgroundColor:
              synced > 0 ? const Color(0xFF059669) : const Color(0xFFF59E0B),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } else {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(outcome['message'] as String? ?? 'Upload failed.'),
          backgroundColor: Colors.redAccent,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<Map<String, dynamic>> _uploadBiometricBytes({
    required Uint8List bytes,
    required String fileName,
  }) async {
    try {
      final uri = Uri.parse('${ApiClient.apiHost}/api/hr/upload-attendance');
      final request = http.MultipartRequest('POST', uri)
        ..headers.addAll(await ApiClient.getMultipartHeaders());
      request.files.add(
        http.MultipartFile.fromBytes('file', bytes, filename: fileName),
      );

      final streamedRes = await request.send();
      final res = await http.Response.fromStream(streamedRes);
      final data = jsonDecode(res.body);

      if (res.statusCode == 200 && data is Map && data['success'] == true) {
        final summary = data['summary'] is Map
            ? data['summary'] as Map
            : const <String, dynamic>{};
        final synced = int.tryParse('${summary['successCount'] ?? 0}') ?? 0;
        final failed = int.tryParse('${summary['failedCount'] ?? 0}') ?? 0;
        final importedMonth = int.tryParse('${data['importedMonth'] ?? ''}');
        final importedYear = int.tryParse('${data['importedYear'] ?? ''}');
        final message = synced == 0
            ? 'No rows synced. $failed row(s) skipped.'
            : 'Synced $synced punches${failed > 0 ? ', $failed unmatched rows' : ''}.';
        return {
          'ok': true,
          'message': message,
          'synced': synced,
          'importedMonth': importedMonth,
          'importedYear': importedYear,
        };
      }

      final errMsg = (data is Map ? data['message'] : null)?.toString();
      return {
        'ok': false,
        'message': (errMsg != null && errMsg.isNotEmpty)
            ? errMsg
            : 'Upload failed (HTTP ${res.statusCode}).',
      };
    } catch (e) {
      return {
        'ok': false,
        'message': 'Network error: $e',
      };
    }
  }

  // 2. 📤 UPLOAD BIOMETRIC EXCEL DUMP MODAL
//   void _openUploadDialog() {
//     String? pickedFileName;
//     Uint8List? pickedFileBytes;
//     bool isUploading = false;
//     String? statusMsg;
//     bool isError = false;
// 
//     showDialog(
//       context: context,
//       barrierDismissible: !isUploading,
//       builder: (ctx) => StatefulBuilder(
//         builder: (context, setDialogState) {
//           final isDark = ThemeController.isDarkMode.value;
//           final dialogBg = isDark ? const Color(0xFF0F172A) : Colors.white;
//           final textTitle = isDark ? Colors.white : const Color(0xFF0F172A);
//           final textSub = isDark ? Colors.white60 : const Color(0xFF64748B);
//           final cardBorder = isDark ? Colors.white.withValues(alpha: 0.1) : const Color(0xFF94A3B8);
// 
//           return Dialog(
//             backgroundColor: dialogBg,
//             shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
//             child: Container(
//               width: 480,
//               padding: const EdgeInsets.all(24),
//               child: Column(
//                 mainAxisSize: MainAxisSize.min,
//                 children: [
//                   Row(
//                     children: [
//                       Container(
//                         padding: const EdgeInsets.all(8),
//                         decoration: BoxDecoration(
//                           color: const Color(0xFF059669).withValues(alpha: 0.15),
//                           borderRadius: BorderRadius.circular(10),
//                         ),
//                         child: const Icon(Icons.upload_file_rounded, color: Color(0xFF10B981), size: 22),
//                       ),
//                       const SizedBox(width: 12),
//                       Expanded(
//                         child: Column(
//                           crossAxisAlignment: CrossAxisAlignment.start,
//                           children: [
//                             Text('Import Biometric Attendance', style: TextStyle(color: textTitle, fontSize: 16, fontWeight: FontWeight.bold)),
//                             Text('Upload .xlsx or .csv face/fingerprint machine dump', style: TextStyle(color: textSub, fontSize: 11)),
//                           ],
//                         ),
//                       ),
//                       IconButton(
//                         icon: const Icon(Icons.close_rounded),
//                         onPressed: isUploading ? null : () => Navigator.pop(ctx),
//                       ),
//                     ],
//                   ),
//                   const SizedBox(height: 20),
// 
                  // File Picker Container
//                   InkWell(
//                     borderRadius: BorderRadius.circular(14),
//                     onTap: isUploading ? null : () async {
//                       final result = await FilePicker.platform.pickFiles(
//                         type: FileType.custom,
//                         allowedExtensions: ['xlsx', 'xls', 'csv'],
//                         withData: true,
//                       );
//                       if (result != null && result.files.isNotEmpty) {
//                         setDialogState(() {
//                           pickedFileName = result.files.first.name;
//                           pickedFileBytes = result.files.first.bytes;
//                           statusMsg = null;
//                         });
//                       }
//                     },
//                     child: Container(
//                       width: double.infinity,
//                       padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
//                       decoration: BoxDecoration(
//                         color: isDark ? Colors.white.withValues(alpha: 0.04) : const Color(0xFFF8FAFC),
//                         borderRadius: BorderRadius.circular(14),
//                         border: Border.all(color: cardBorder),
//                       ),
//                       child: Column(
//                         children: [
//                           Icon(
//                             pickedFileName != null ? Icons.check_circle_rounded : Icons.cloud_upload_outlined,
//                             color: pickedFileName != null ? const Color(0xFF10B981) : const Color(0xFF059669),
//                             size: 42,
//                           ),
//                           const SizedBox(height: 10),
//                           Text(
//                             pickedFileName ?? 'Click to browse Excel / CSV file',
//                             style: TextStyle(color: textTitle, fontSize: 13, fontWeight: FontWeight.w600),
//                             textAlign: TextAlign.center,
//                           ),
//                           const SizedBox(height: 4),
//                           Text('Supports UserID, ProcessDate, Punch1, Punch2', style: TextStyle(color: textSub, fontSize: 11)),
//                         ],
//                       ),
//                     ),
//                   ),
// 
//                   if (statusMsg != null) ...[
//                     const SizedBox(height: 12),
//                     Container(
//                       padding: const EdgeInsets.all(10),
//                       decoration: BoxDecoration(
//                         color: isError ? Colors.redAccent.withValues(alpha: 0.12) : const Color(0xFF10B981).withValues(alpha: 0.12),
//                         borderRadius: BorderRadius.circular(8),
//                       ),
//                       child: Text(
//                         statusMsg!,
//                         style: TextStyle(fontSize: 12, color: isError ? Colors.redAccent : const Color(0xFF10B981)),
//                         textAlign: TextAlign.center,
//                       ),
//                     ),
//                   ],
// 
//                   const SizedBox(height: 20),
//                   ElevatedButton.icon(
//                     style: ElevatedButton.styleFrom(
//                       backgroundColor: const Color(0xFF059669),
//                       foregroundColor: Colors.white,
//                       minimumSize: const Size(double.infinity, 46),
//                       shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
//                       elevation: 0,
//                     ),
//                     onPressed: (pickedFileBytes == null || isUploading)
//                         ? null
//                         : () async {
//                             setDialogState(() {
//                               isUploading = true;
//                               statusMsg = null;
//                             });
//                             try {
//                               final uri = Uri.parse('${ApiClient.apiHost}/api/hr/upload-attendance');
//                               final request = http.MultipartRequest('POST', uri)
//                                 ..headers.addAll(await ApiClient.getMultipartHeaders());
// 
//                               request.files.add(
//                                 http.MultipartFile.fromBytes(
//                                   'file',
//                                   pickedFileBytes!,
//                                   filename: pickedFileName,
//                                 ),
//                               );
// 
//                               final streamRes = await request.send();
//                               final res = await http.Response.fromStream(streamRes);
//                               final json = jsonDecode(res.body);
// 
//                               if (res.statusCode == 200 && json['success'] == true) {
//                                 Navigator.pop(ctx);
//                                 final impMonth = json['importedMonth'];
//                                 final impYear = json['importedYear'];
//                                 if (impMonth != null && impYear != null) {
//                                   setState(() {
//                                     _selectedMonth = impMonth;
//                                     _selectedYear = impYear;
//                                     _customDateRange = null;
//                                   });
//                                 }
//                                 _fetchAttendance(); // Refresh table!
//                                 ScaffoldMessenger.of(context).showSnackBar(
//                                   SnackBar(
//                                     content: Text(json['message'] ?? 'Attendance synced successfully!'),
//                                     backgroundColor: const Color(0xFF059669),
//                                     behavior: SnackBarBehavior.floating,
//                                   ),
//                                 );
//                               } else {
//                                 setDialogState(() {
//                                   isUploading = false;
//                                   isError = true;
//                                   statusMsg = json['message'] ?? 'Upload failed.';
//                                 });
//                               }
//                             } catch (e) {
//                               setDialogState(() {
//                                 isUploading = false;
//                                 isError = true;
//                                 statusMsg = 'Network error: $e';
//                               });
//                             }
//                           },
//                     icon: isUploading
//                         ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
//                         : const Icon(Icons.sync_rounded),
//                     label: Text(isUploading ? 'Processing Machine Dump...' : 'Process & Sync Attendance'),
//                   ),
//                 ],
//               ),
//             ),
//           );
//         },
//       ),
//     );
//   }

  // 3. ✏️ MANUAL ATTENDANCE OVERRIDE DIALOG
  void _openEditAttendanceDialog(dynamic row) {
    final attendanceId = row['attendance_id'];
    String selectedStatus = row['status'] ?? 'Present';
    bool statusManuallyChanged = false;
    final inCtrl = TextEditingController(text: row['check_in_time'] ?? '');
    final outCtrl = TextEditingController(text: row['check_out_time'] ?? '');
    bool isSaving = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          final isDark = ThemeController.isDarkMode.value;
          final dialogBg = isDark ? const Color(0xFF0F172A) : Colors.white;
          final textTitle = isDark ? Colors.white : const Color(0xFF0F172A);
          final textSub = isDark ? Colors.white60 : const Color(0xFF64748B);
          final cardBorder = isDark ? Colors.white.withValues(alpha: 0.1) : const Color(0xFF94A3B8);

          return Dialog(
            backgroundColor: dialogBg,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            child: Container(
              width: 420,
              padding: const EdgeInsets.all(22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF59E0B).withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.edit_calendar_rounded, color: Color(0xFFF59E0B), size: 20),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Manual Attendance Override', style: TextStyle(color: textTitle, fontSize: 16, fontWeight: FontWeight.bold)),
                            Text('${row['full_name']} • Date: ${row['work_date']}', style: TextStyle(color: textSub, fontSize: 11)),
                          ],
                        ),
                      ),
                      IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.pop(ctx)),
                    ],
                  ),
                  const Divider(height: 24),

                  // Status Dropdown
                  Text('Attendance Status', style: TextStyle(color: textTitle, fontSize: 12, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: isDark ? Colors.white.withValues(alpha: 0.05) : const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: cardBorder),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: selectedStatus,
                        isExpanded: true,
                        dropdownColor: dialogBg,
                        style: TextStyle(color: textTitle, fontSize: 13),
                        items: ['Present', 'Late', 'Half-Day', 'Short Leave', 'Missing', 'Weekly Off', 'Absent'].map((s) {
                          return DropdownMenuItem(value: s, child: Text(s));
                        }).toList(),
                        onChanged: (val) {
                          if (val != null) {
                            setDialogState(() {
                              selectedStatus = val;
                              statusManuallyChanged = true;
                            });
                          }
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // In-Time & Out-Time Inputs
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Check-In Time', style: TextStyle(color: textTitle, fontSize: 12, fontWeight: FontWeight.w600)),
                            const SizedBox(height: 6),
                            TextField(
                              controller: inCtrl,
                              style: TextStyle(color: textTitle, fontSize: 13),
                              decoration: InputDecoration(
                                hintText: '09:00:00',
                                hintStyle: TextStyle(color: textSub, fontSize: 11),
                                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                filled: true,
                                fillColor: isDark ? Colors.white.withValues(alpha: 0.05) : const Color(0xFFF8FAFC),
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: cardBorder)),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Check-Out Time', style: TextStyle(color: textTitle, fontSize: 12, fontWeight: FontWeight.w600)),
                            const SizedBox(height: 6),
                            TextField(
                              controller: outCtrl,
                              style: TextStyle(color: textTitle, fontSize: 13),
                              decoration: InputDecoration(
                                hintText: '18:00:00',
                                hintStyle: TextStyle(color: textSub, fontSize: 11),
                                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                filled: true,
                                fillColor: isDark ? Colors.white.withValues(alpha: 0.05) : const Color(0xFFF8FAFC),
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: cardBorder)),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),

                  // Save Override Button
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF059669),
                      foregroundColor: Colors.white,
                      minimumSize: const Size(double.infinity, 45),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      elevation: 0,
                    ),
                    onPressed: isSaving ? null : () async {
                      setDialogState(() => isSaving = true);
                      try {
                        final res = await ApiClient.put(
                          Uri.parse('${ApiClient.apiHost}/api/hr/attendance/$attendanceId'),
                          headers: {'Content-Type': 'application/json'},
                          body: jsonEncode({
                            'status': selectedStatus,
                            'check_in': inCtrl.text.trim(),
                            'check_out': outCtrl.text.trim(),
                            'auto_recalculate': !statusManuallyChanged,
                          }),
                        );
                        final json = jsonDecode(res.body);
                        if (res.statusCode == 200 && json['success'] == true) {
                          Navigator.pop(ctx);
                          _fetchAttendance();
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(json['message'] ?? 'Record updated!'), backgroundColor: const Color(0xFF059669), behavior: SnackBarBehavior.floating),
                          );
                        } else {
                          setDialogState(() => isSaving = false);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(json['message'] ?? 'Update failed'), backgroundColor: Colors.redAccent, behavior: SnackBarBehavior.floating),
                          );
                        }
                      } catch (e) {
                        setDialogState(() => isSaving = false);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Error: $e'), backgroundColor: Colors.redAccent, behavior: SnackBarBehavior.floating),
                        );
                      }
                    },
                    child: Text(isSaving ? 'Saving Changes...' : 'Save Override Changes'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  // 4. 👤 SINGLE EMPLOYEE ATTENDANCE HISTORY MODAL
  void _openEmployeeHistoryModal(dynamic emp) {
    final empLogs = _attendanceRecords.where((r) => r['employee_id'] == emp['employee_id']).toList();
    if (MediaQuery.sizeOf(context).width < 700) {
      _openMobileDailyPunchLogsSheet(emp, empLogs);
      return;
    }
    showDialog(
      context: context,
      builder: (ctx) {
        final isDark = ThemeController.isDarkMode.value;
        final dialogBg = isDark ? const Color(0xFF0F172A) : Colors.white;
        final textTitle = isDark ? Colors.white : const Color(0xFF0F172A);
        final textSub = isDark ? Colors.white60 : const Color(0xFF64748B);
        final gridBorderColor = isDark ? Colors.white24 : const Color(0xFFCBD5E1);

        final empLogs = _attendanceRecords.where((r) => r['employee_id'] == emp['employee_id']).toList();

        final memberPresent = empLogs.where((r) => r['status'] == 'Present').length;
        final memberLate = empLogs.where((r) => r['status'] == 'Late').length;
        final memberHalfDay = empLogs.where((r) => r['status'] == 'Half-Day').length;
        final memberAbsent = empLogs.where((r) => r['status'] == 'Absent' && !isSundayAttendanceRecord(r)).length;

        const dayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

        Widget cellText(String text, {Color? color, bool isBold = false, bool isHeader = false, TextAlign align = TextAlign.left}) {
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            child: Text(
              text,
              textAlign: align,
              style: TextStyle(
                color: color ?? textTitle,
                fontWeight: (isBold || isHeader) ? FontWeight.bold : FontWeight.normal,
                fontSize: 12,
              ),
            ),
          );
        }

        return Dialog(
          backgroundColor: dialogBg,
          insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: Container(
            width: 720,
            constraints: const BoxConstraints(maxHeight: 560),
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 1. Header: Member Details & Close
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            emp['full_name'] ?? 'Staff Member',
                            style: TextStyle(color: textTitle, fontSize: 16, fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Code: ${emp['emp_code'] ?? '-'}  |  Dept: ${emp['department_name'] ?? '-'}',
                            style: TextStyle(color: textSub, fontSize: 11.5),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, size: 20),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const Divider(height: 18),

                // 2. Stats
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Attendance Records: ${empLogs.length}',
                      style: TextStyle(color: textTitle, fontSize: 12.5, fontWeight: FontWeight.bold),
                    ),
                    Text(
                      'Present: $memberPresent  |  Late: $memberLate  |  Half-Day: $memberHalfDay  |  Absent: $memberAbsent',
                      style: TextStyle(color: textSub, fontSize: 11.5, fontWeight: FontWeight.w500),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // 3. 100% Full Width Table (Zero Side Gaps)
                Flexible(
                  child: empLogs.isEmpty
                      ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Center(
                      child: Text('No attendance records found for this period.', style: TextStyle(color: textSub)),
                    ),
                  )
                      : SingleChildScrollView(
                    child: Table(
                      border: TableBorder.all(color: gridBorderColor, width: 1),
                      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                      columnWidths: const {
                        0: FlexColumnWidth(0.5),  // #
                        1: FlexColumnWidth(1.6),  // Date
                        2: FlexColumnWidth(0.9),  // Day
                        3: FlexColumnWidth(1.3),  // In Time
                        4: FlexColumnWidth(1.3),  // Out Time
                        5: FlexColumnWidth(1.2),  // Duration
                        6: FlexColumnWidth(1.3),  // Status
                        7: FlexColumnWidth(0.8),  // Action
                      },
                      children: [
                        // Header Row
                        TableRow(
                          decoration: BoxDecoration(
                            color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
                          ),
                          children: [
                            cellText('#', isHeader: true, align: TextAlign.center),
                            cellText('Date', isHeader: true),
                            cellText('Day', isHeader: true),
                            cellText('In Time', isHeader: true),
                            cellText('Out Time', isHeader: true),
                            cellText('Duration', isHeader: true),
                            cellText('Status', isHeader: true),
                            cellText('Action', isHeader: true, align: TextAlign.center),
                          ],
                        ),
                        // Data Rows
                        ...List.generate(empLogs.length, (i) {
                          final log = empLogs[i];
                          final rawStatus = (log['status'] ?? 'Present').toString();
                          final isSunOff = isSundayAttendanceRecord(log) &&
                              (rawStatus == 'Absent' ||
                                  (isMissingAttendanceTime(log['check_in_time']) &&
                                      isMissingAttendanceTime(log['check_out_time'])));
                          final status = isSunOff ? 'Weekly Off' : rawStatus;
                          final parsedDate = DateTime.tryParse(log['work_date'] ?? '');
                          final dayLabel = parsedDate != null ? dayNames[parsedDate.weekday - 1] : '-';

                          Color statusColor;
                          if (status == 'Present') {
                            statusColor = const Color(0xFF059669);
                          } else if (status == 'Late') {
                            statusColor = const Color(0xFFD97706);
                          } else if (status == 'Half-Day') {
                            statusColor = const Color(0xFF7C3AED);
                          } else if (status == 'Missing') {
                            statusColor = Colors.deepOrange;
                          } else if (status == 'Weekly Off') {
                            statusColor = const Color(0xFF0284C7);
                          } else if (status == 'Short Leave') {
                            statusColor = const Color(0xFFF59E0B);
                          } else {
                            statusColor = Colors.red;
                          }


                          return TableRow(
                            children: [
                              cellText('${i + 1}', color: textSub, align: TextAlign.center),
                              cellText('${log['work_date']}'),
                              cellText(dayLabel, color: dayLabel == 'Sun' ? Colors.red : textTitle),
                              cellText('${log['check_in_time'] ?? '--:--'}'),
                              cellText('${log['check_out_time'] ?? '--:--'}'),
                              cellText(_formatWorkDuration(log['work_minutes'], log['check_in_time'], log['check_out_time']), color: textSub),
                              cellText(status, color: statusColor, isBold: true),
                              Center(
                                child: _canOverride
                                    ? IconButton(
                                  icon: const Icon(Icons.edit_outlined, size: 15),
                                  color: const Color(0xFF059669),
                                  tooltip: 'Edit',
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
                                  onPressed: () {
                                    Navigator.pop(ctx);
                                    _openEditAttendanceDialog(log);
                                  },
                                )
                                    : const SizedBox.shrink(),
                              ),
                            ],
                          );
                        }),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _openMobileDailyPunchLogsSheet(dynamic emp, List<dynamic> empLogs) {
    const fullDays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: false,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.84,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFFE2E8F0),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 14, 12, 12),
                  child: Row(
                    children: [
                      const Icon(Icons.history_rounded, color: Color(0xFF059669), size: 21),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Daily Punch Logs (${empLogs.length})',
                          style: const TextStyle(
                            color: Color(0xFF0F172A),
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(ctx),
                        icon: const Icon(Icons.close_rounded, color: Color(0xFF475569), size: 21),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1, color: Color(0xFFCBD5E1)),
                Flexible(
                  child: empLogs.isEmpty
                      ? const Padding(
                          padding: EdgeInsets.symmetric(vertical: 40),
                          child: Center(
                            child: Text(
                              'No attendance logs found.',
                              style: TextStyle(color: Color(0xFF64748B), fontSize: 13),
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
                          shrinkWrap: true,
                          itemCount: empLogs.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 12),
                          itemBuilder: (_, i) {
                            final log = empLogs[i];
                            final dt = DateTime.tryParse(log['work_date']?.toString() ?? '');
                            final dayFull = dt != null ? fullDays[dt.weekday - 1] : '';
                            final status = (log['status'] ?? 'Absent').toString();
                            final inTime = isMissingAttendanceTime(log['check_in_time'])
                                ? '--:--'
                                : '${log['check_in_time']}';
                            final outTime = isMissingAttendanceTime(log['check_out_time'])
                                ? '--:--'
                                : '${log['check_out_time']}';
                            final rawDur = _formatWorkDuration(
                              log['work_minutes'],
                              log['check_in_time'],
                              log['check_out_time'],
                            );
                            final durText = (outTime == '--:--' && (rawDur == '0h 0m' || rawDur == '--'))
                                ? '--'
                                : rawDur;

                            Color pillBg = const Color(0xFFFEE2E2);
                            Color pillBorder = const Color(0xFFFCA5A5);
                            Color pillText = const Color(0xFFEF4444);
                            if (status == 'Present' || status == 'Missing') {
                              pillBg = const Color(0xFFECFDF5);
                              pillBorder = const Color(0xFFA7F3D0);
                              pillText = const Color(0xFF059669);
                            } else if (status == 'Late' || status == 'Short Leave') {
                              pillBg = const Color(0xFFFEF3C7);
                              pillBorder = const Color(0xFFFCD34D);
                              pillText = const Color(0xFFD97706);
                            } else if (status == 'Half-Day') {
                              pillBg = const Color(0xFFEDE9FE);
                              pillBorder = const Color(0xFFC4B5FD);
                              pillText = const Color(0xFF7C3AED);
                            } else if (status == 'Weekly Off' || status == 'Holiday') {
                              pillBg = const Color(0xFFE0F2FE);
                              pillBorder = const Color(0xFF7DD3FC);
                              pillText = const Color(0xFF0284C7);
                            }

                            return Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: const Color(0xFFCBD5E1)),
                              ),
                              child: Column(
                                children: [
                                  Row(
                                    children: [
                                      const Icon(Icons.calendar_today_outlined, size: 15, color: Color(0xFF059669)),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: RichText(
                                          text: TextSpan(
                                            children: [
                                              TextSpan(
                                                text: '${log['work_date'] ?? ''}',
                                                style: const TextStyle(
                                                  color: Color(0xFF0F172A),
                                                  fontSize: 13.5,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                              if (dayFull.isNotEmpty)
                                                TextSpan(
                                                  text: '  ($dayFull)',
                                                  style: const TextStyle(
                                                    color: Color(0xFF64748B),
                                                    fontSize: 12.5,
                                                    fontWeight: FontWeight.w500,
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                        decoration: BoxDecoration(
                                          color: pillBg,
                                          borderRadius: BorderRadius.circular(8),
                                          border: Border.all(color: pillBorder),
                                        ),
                                        child: Text(
                                          status,
                                          style: TextStyle(
                                            color: pillText,
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                      if (_canOverride) ...[
                                        const SizedBox(width: 6),
                                        InkWell(
                                          borderRadius: BorderRadius.circular(8),
                                          onTap: () {
                                            Navigator.pop(ctx);
                                            _openEditAttendanceDialog(log);
                                          },
                                          child: const Padding(
                                            padding: EdgeInsets.all(4),
                                            child: Icon(Icons.edit_outlined, size: 17, color: Color(0xFF059669)),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  Container(
                                    padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF8FAFC),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: IntrinsicHeight(
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: _punchMetricCol(
                                              icon: Icons.login_rounded,
                                              iconColor: const Color(0xFF059669),
                                              label: 'In Time',
                                              value: inTime,
                                            ),
                                          ),
                                          const VerticalDivider(width: 1, color: Color(0xFFCBD5E1)),
                                          Expanded(
                                            child: _punchMetricCol(
                                              icon: Icons.logout_rounded,
                                              iconColor: const Color(0xFFF59E0B),
                                              label: 'Out Time',
                                              value: outTime,
                                            ),
                                          ),
                                          const VerticalDivider(width: 1, color: Color(0xFFCBD5E1)),
                                          Expanded(
                                            child: _punchMetricCol(
                                              icon: Icons.timer_outlined,
                                              iconColor: const Color(0xFF2563EB),
                                              label: 'Duration',
                                              value: durText,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _punchMetricCol({
    required IconData icon,
    required Color iconColor,
    required String label,
    required String value,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 13, color: iconColor),
            const SizedBox(width: 4),
            Text(
              label,
              style: const TextStyle(color: Color(0xFF64748B), fontSize: 11, fontWeight: FontWeight.w500),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: const TextStyle(
            color: Color(0xFF0F172A),
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }

  // Mini helper badge for modal top bar
//   Widget _buildMiniStatBadge(String label, int count, Color color) {
//     return Container(
//       padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
//       decoration: BoxDecoration(
//         color: color.withValues(alpha: 0.12),
//         borderRadius: BorderRadius.circular(6),
//         border: Border.all(color: color.withValues(alpha: 0.3)),
//       ),
//       child: Text(
//         '$label: $count',
//         style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.bold),
//       ),
//     );
//   }

  @override
  Widget build(BuildContext context) {
    final isDark = ThemeController.isDarkMode.value;
    final textTitle = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSub = isDark ? Colors.white.withValues(alpha: 0.6) : const Color(0xFF475569);
    final cardBg = isDark ? const Color(0xFF030D08).withValues(alpha: 0.55) : Colors.white;
    final cardBorder = isDark ? Colors.white.withValues(alpha: 0.1) : const Color(0xFF94A3B8);
    // Phones get a card list instead of the wide 10-column DataTable.
    final isMobileView = MediaQuery.of(context).size.width < 650;

    // KPI Counts
    final totalPresent = _filteredRecords.where((r) => r['status'] == 'Present').length;
    final totalLate = _filteredRecords.where((r) => r['status'] == 'Late').length;
    final totalAbsent = _filteredRecords.where((r) => r['status'] == 'Absent' && !isSundayAttendanceRecord(r)).length;
    final totalHalfDay = _filteredRecords.where((r) => r['status'] == 'Half-Day').length;

    final searchFieldRadius = isMobileView ? 22.0 : 9.0;
    final dropdownRadius = isMobileView ? 20.0 : 9.0;

    final searchField = SizedBox(
      height: isMobileView ? 42 : 36,
      child: TextField(
        onChanged: (val) {
          _searchQuery = val;
          _applySearchFilter();
        },
        style: TextStyle(color: textTitle, fontSize: 12.5),
        textAlignVertical: TextAlignVertical.center,
        decoration: InputDecoration(
          hintText: 'Search staff / code...',
          hintStyle: TextStyle(color: textSub, fontSize: 12),
          prefixIcon: Icon(Icons.search, size: 16, color: textSub),
          prefixIconConstraints: const BoxConstraints(minWidth: 36, minHeight: 36),
          isDense: true,
          filled: true,
          fillColor: cardBg,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(searchFieldRadius), borderSide: BorderSide(color: cardBorder)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(searchFieldRadius), borderSide: BorderSide(color: cardBorder)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(searchFieldRadius), borderSide: const BorderSide(color: Color(0xFF059669), width: 1.4)),
        ),
      ),
    );

    final dropdownRow = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          Container(
            height: isMobileView ? 38 : 36,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(dropdownRadius),
              border: Border.all(color: cardBorder),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<int>(
                value: _selectedMonth,
                isDense: true,
                dropdownColor: isDark ? const Color(0xFF0F172A) : Colors.white,
                style: TextStyle(color: textTitle, fontSize: 12),
                items: [
                  const DropdownMenuItem(value: 0, child: Text('All Months')),
                  ...List.generate(12, (i) => i + 1).map((m) {
                    return DropdownMenuItem(value: m, child: Text(_monthNames[m - 1]));
                  }),
                ],
                onChanged: (val) {
                  if (val != null) {
                    setState(() {
                      _selectedMonth = val;
                      _customDateRange = null;
                    });
                    _fetchAttendance();
                  }
                },
              ),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            height: isMobileView ? 38 : 36,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(dropdownRadius),
              border: Border.all(color: cardBorder),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<int>(
                value: _selectedYear,
                isDense: true,
                dropdownColor: isDark ? const Color(0xFF0F172A) : Colors.white,
                style: TextStyle(color: textTitle, fontSize: 12),
                items: (() {
                  final maxY = DateTime.now().year + 1;
                  final years = <int>{
                    for (int y = 2024; y <= maxY; y++) y,
                    _selectedYear,
                  }.toList()..sort();
                  return years.map((y) {
                    return DropdownMenuItem(value: y, child: Text('$y'));
                  }).toList();
                })(),
                onChanged: (val) {
                  if (val != null) {
                    setState(() {
                      _selectedYear = val;
                      _customDateRange = null;
                    });
                    _fetchAttendance();
                  }
                },
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            height: isMobileView ? 38 : 36,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: textTitle,
                side: BorderSide(color: cardBorder),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(dropdownRadius)),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
              ),
              icon: const Icon(Icons.date_range_rounded, size: 15),
              label: Text(_customDateRange == null ? 'Custom Range' : 'Active Range', style: const TextStyle(fontSize: 12)),
              onPressed: () async {
                final picked = await showDateRangePicker(
                  context: context,
                  firstDate: DateTime(2020),
                  lastDate: DateTime(2030),
                );
                if (picked != null) {
                  setState(() => _customDateRange = picked);
                  _fetchAttendance();
                }
              },
            ),
          ),
          if (_customDateRange != null) ...[
            const SizedBox(width: 4),
            IconButton(
              tooltip: 'Reset Custom Range',
              icon: const Icon(Icons.close_rounded, size: 16),
              onPressed: () {
                setState(() => _customDateRange = null);
                _fetchAttendance();
              },
            ),
          ],
        ],
      ),
    );

    final mobileStatsStrip = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Align(
        alignment: Alignment.centerLeft,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _buildStatPill('Total Staff Active', _monthlyEmployeeSummaries.length, const Color(0xFF0284C7)),
              const SizedBox(width: 10),
              _buildStatPill('Total Punches', _filteredRecords.length, const Color(0xFF6366F1)),
              const SizedBox(width: 10),
              _buildStatPill('Present', totalPresent, const Color(0xFF10B981)),
              const SizedBox(width: 10),
              _buildStatPill('Late', totalLate, const Color(0xFFF59E0B)),
              const SizedBox(width: 10),
              _buildStatPill('Half-Day', totalHalfDay, const Color(0xFF8B5CF6)),
              const SizedBox(width: 10),
              _buildStatPill('Missing', _filteredRecords.where((r) => r['status'] == 'Missing').length, Colors.deepOrange),
              const SizedBox(width: 10),
              _buildStatPill('Absent', totalAbsent, Colors.redAccent),
            ],
          ),
        ),
      ),
    );

    final mainBody = SafeArea(
      child: isMobileView
          ? ListView(
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.only(bottom: 90),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          IconButton(
                            icon: Icon(Icons.arrow_back_rounded, color: textTitle),
                            onPressed: () => Navigator.pop(context),
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              'Biometric Attendance & Logs',
                              style: TextStyle(color: textTitle, fontSize: 16.5, fontWeight: FontWeight.bold),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.only(left: 48, bottom: 4),
                        child: Text(
                          'Offline face scanner dumps, punctuality & manual overrides',
                          style: TextStyle(color: textSub, fontSize: 11),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      searchField,
                      const SizedBox(height: 10),
                      dropdownRow,
                    ],
                  ),
                ),
                mobileStatsStrip,
                const SizedBox(height: 6),
                if (_isLoading)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 60),
                    child: Center(child: CircularProgressIndicator(color: Color(0xFF059669))),
                  )
                else if (_monthlyEmployeeSummaries.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 60),
                    child: Center(child: Text('No attendance records found for this period.', style: TextStyle(color: textSub))),
                  )
                else
                  _buildMobileAttendanceList(cardBg, cardBorder, textTitle, textSub, isDark, shrinkWrap: true),
              ],
            )
          : Column(
        children: [
              // 1. TOP HEADER + UPLOAD BUTTON (Desktop)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Biometric Attendance & Logs', style: TextStyle(color: textTitle, fontSize: 18, fontWeight: FontWeight.bold)),
                          Text('Offline face scanner dumps, punctuality & manual overrides', style: TextStyle(color: textSub, fontSize: 11.5)),
                        ],
                      ),
                    ),
                    if (_canImportExcel)
                      ElevatedButton.icon(
                        icon: const Icon(Icons.upload_file_rounded, size: 16),
                        label: const Text('Upload Machine Dump', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF059669),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                        ),
                        onPressed: _openBiometricImport,
                      ),
                  ],
                ),
              ),

              // 2. FILTER & SEARCH BAR (Desktop)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 30),
                child: Row(
                  children: [
                    SizedBox(width: 240, child: searchField),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Center(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              _buildStatPill('Total Staff Active', _monthlyEmployeeSummaries.length, const Color(0xFF0284C7)),
                              const SizedBox(width: 8),
                              _buildStatPill('Total Punches', _filteredRecords.length, const Color(0xFF6366F1)),
                              const SizedBox(width: 8),
                              _buildStatPill('Present', totalPresent, const Color(0xFF10B981)),
                              const SizedBox(width: 8),
                              _buildStatPill('Late', totalLate, const Color(0xFFF59E0B)),
                              const SizedBox(width: 8),
                              _buildStatPill('Half-Day', totalHalfDay, const Color(0xFF8B5CF6)),
                              const SizedBox(width: 8),
                              _buildStatPill('Missing', _filteredRecords.where((r) => r['status'] == 'Missing').length, Colors.deepOrange),
                              const SizedBox(width: 8),
                              _buildStatPill('Absent', totalAbsent, Colors.redAccent),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    dropdownRow,
                  ],
                ),
              ),

              // 4. MONTHLY EMPLOYEE ATTENDANCE SUMMARY TABLE (Desktop)
              Expanded(
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator(color: Color(0xFF059669)))
                    : _monthlyEmployeeSummaries.isEmpty
                    ? Center(child: Text('No attendance records found for this period.', style: TextStyle(color: textSub)))
                    : Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Container(
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: cardBg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: cardBorder),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.04),
                          blurRadius: 10,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: LayoutBuilder(
                      builder: (context, tableConstraints) => SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(minWidth: tableConstraints.maxWidth),
                          child: SingleChildScrollView(
                            scrollDirection: Axis.vertical,
                            child: DataTable(
                              headingRowColor: WidgetStateProperty.all(
                                isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC),
                              ),
                          headingTextStyle: TextStyle(
                            color: textTitle,
                            fontWeight: FontWeight.bold,
                            fontSize: 12.5,
                            letterSpacing: 0.2,
                          ),
                          dataRowColor: WidgetStateProperty.resolveWith<Color?>((Set<WidgetState> states) {
                            if (states.contains(WidgetState.hovered)) {
                              return const Color(0xFF059669).withValues(alpha: 0.08);
                            }
                            return null;
                          }),
                          dataRowMinHeight: 48,
                          dataRowMaxHeight: 54,
                          horizontalMargin: 16,
                          columnSpacing: 22,
                          dividerThickness: 0.7,
                          showCheckboxColumn: false,
                          columns: const [
                            DataColumn(label: Text('#')),
                            DataColumn(label: Text('EMPLOYEE')),
                            DataColumn(label: Text('EMP CODE')),
                            DataColumn(label: Text('MONTH DAYS')),
                            DataColumn(label: Text('MISSING DATA')),
                            DataColumn(label: Text('PRESENT')),
                            DataColumn(label: Text('LATE')),
                            DataColumn(label: Text('HALF-DAY')),
                            // TOTAL WORKED replaced with PAID / UNPAID
                            // DataColumn(label: Text('TOTAL WORKED')),
                            DataColumn(label: Text('PAID')),
                            DataColumn(label: Text('UNPAID')),
                            DataColumn(label: Text('ACTION')),
                          ],
                          rows: List<DataRow>.generate(_monthlyEmployeeSummaries.length, (index) {
                            final emp = _monthlyEmployeeSummaries[index];
                            final name = emp['full_name'] ?? 'Staff Member';
                            final initial = name.isNotEmpty ? name[0].toUpperCase() : 'E';
                            final totalPunches = emp['total_punches'] ?? 0;
                            final present = emp['present_count'] ?? 0;
                            final lateCount = emp['late_count'] ?? 0;
                            final halfDay = emp['half_day_count'] ?? 0;
                            // TOTAL WORKED replaced with PAID / UNPAID
                            // final totalMins = int.tryParse('${emp['total_minutes'] ?? 0}') ?? 0;
                            // final durationStr = '${totalMins ~/ 60}h ${totalMins % 60}m';
                            final paidDays = int.tryParse('${emp['paid_leave_days'] ?? 0}') ?? 0;
                            final unpaidDays = int.tryParse('${emp['unpaid_leave_days'] ?? 0}') ?? 0;
                            final missingDataCount = int.tryParse('${emp['missing_data_count'] ?? 0}') ?? 0;

                            return DataRow(
                              onSelectChanged: (_) => _openEmployeeHistoryModal(emp),
                              cells: [
                                // 1. Index
                                DataCell(Text('${index + 1}', style: TextStyle(color: textSub, fontSize: 12))),

                                // 2. Employee (Avatar + Full Name)
                                DataCell(
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      CircleAvatar(
                                        radius: 13,
                                        backgroundColor: const Color(0xFF059669).withValues(alpha: 0.15),
                                        child: Text(
                                          initial,
                                          style: const TextStyle(
                                            color: Color(0xFF10B981),
                                            fontWeight: FontWeight.bold,
                                            fontSize: 11,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        name,
                                        style: TextStyle(color: textTitle, fontWeight: FontWeight.w600, fontSize: 13),
                                      ),
                                    ],
                                  ),
                                ),

                                // 3. Emp Code
                                DataCell(
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF0284C7).withValues(alpha: 0.1),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      '${emp['emp_code'] ?? 'N/A'}',
                                      style: const TextStyle(color: Color(0xFF0284C7), fontSize: 11, fontWeight: FontWeight.bold),
                                    ),
                                  ),
                                ),

                                // 4. Total Punches / Days in Selected Period
                                DataCell(
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.calendar_today_rounded, size: 12, color: textSub),
                                      const SizedBox(width: 5),
                                      Text('$totalPunches Days', style: TextStyle(color: textTitle, fontSize: 12, fontWeight: FontWeight.w500)),
                                    ],
                                  ),
                                ),

                                // 6. Missing In/Out value warning for admin
                                DataCell(
                                  Tooltip(
                                    message: missingDataCount > 0
                                        ? '$missingDataCount record(s) have missing In/Out time. Work-duration calculation may be incomplete.'
                                        : 'In/Out time available for all records.',
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: missingDataCount > 0
                                            ? const Color(0xFFF59E0B).withValues(alpha: 0.12)
                                            : const Color(0xFF64748B).withValues(alpha: 0.08),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color: missingDataCount > 0
                                              ? const Color(0xFFF59E0B).withValues(alpha: 0.40)
                                              : const Color(0xFFE2E8F0),
                                        ),
                                      ),
                                      child: Text(
                                        missingDataCount > 0 ? '$missingDataCount Missing Data' : 'OK',
                                        style: TextStyle(
                                          color: missingDataCount > 0 ? const Color(0xFFB45309) : textSub,
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),

                                // 7. Present Count Badge
                                DataCell(
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF10B981).withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.35)),
                                    ),
                                    child: Text(
                                      '$present Present',
                                      style: const TextStyle(color: Color(0xFF10B981), fontSize: 11, fontWeight: FontWeight.bold),
                                    ),
                                  ),
                                ),

                                // 7. Late Count
                                DataCell(
                                  lateCount > 0
                                      ? Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFF59E0B).withValues(alpha: 0.12),
                                            borderRadius: BorderRadius.circular(6),
                                            border: Border.all(color: const Color(0xFFF59E0B).withValues(alpha: 0.35)),
                                          ),
                                          child: Text(
                                            '$lateCount Late',
                                            style: const TextStyle(color: Color(0xFFF59E0B), fontSize: 11, fontWeight: FontWeight.bold),
                                          ),
                                        )
                                      : Text('0', style: TextStyle(color: textSub, fontSize: 12)),
                                ),

                                // 8. Half-Day Count
                                DataCell(
                                  halfDay > 0
                                      ? Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF8B5CF6).withValues(alpha: 0.12),
                                            borderRadius: BorderRadius.circular(6),
                                            border: Border.all(color: const Color(0xFF8B5CF6).withValues(alpha: 0.35)),
                                          ),
                                          child: Text(
                                            '$halfDay Half-Day',
                                            style: const TextStyle(color: Color(0xFF8B5CF6), fontSize: 11, fontWeight: FontWeight.bold),
                                          ),
                                        )
                                      : Text('0', style: TextStyle(color: textSub, fontSize: 12)),
                                ),

                                // 9. Paid / Unpaid Leave (old TOTAL WORKED commented out)
                                // DataCell(
                                //   Row(
                                //     mainAxisSize: MainAxisSize.min,
                                //     children: [
                                //       const Icon(Icons.timer_outlined, size: 13, color: Color(0xFF0284C7)),
                                //       const SizedBox(width: 5),
                                //       Text(
                                //         durationStr,
                                //         style: TextStyle(color: textTitle, fontSize: 12, fontWeight: FontWeight.w600),
                                //       ),
                                //     ],
                                //   ),
                                // ),
                                DataCell(
                                  paidDays > 0
                                      ? Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF10B981).withValues(alpha: 0.12),
                                            borderRadius: BorderRadius.circular(6),
                                            border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.35)),
                                          ),
                                          child: Text(
                                            '$paidDays Paid',
                                            style: const TextStyle(color: Color(0xFF059669), fontSize: 11, fontWeight: FontWeight.bold),
                                          ),
                                        )
                                      : Text('0', style: TextStyle(color: textSub, fontSize: 12)),
                                ),
                                DataCell(
                                  unpaidDays > 0
                                      ? Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFEF4444).withValues(alpha: 0.12),
                                            borderRadius: BorderRadius.circular(6),
                                            border: Border.all(color: const Color(0xFFEF4444).withValues(alpha: 0.35)),
                                          ),
                                          child: Text(
                                            '$unpaidDays Unpaid',
                                            style: const TextStyle(color: Color(0xFFDC2626), fontSize: 11, fontWeight: FontWeight.bold),
                                          ),
                                        )
                                      : Text('0', style: TextStyle(color: textSub, fontSize: 12)),
                                ),

                                // 10. Action Button (Calendar Breakdown View)
                                DataCell(
                                  ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: const Color(0xFF059669).withValues(alpha: 0.12),
                                      foregroundColor: const Color(0xFF059669),
                                      elevation: 0,
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                                      minimumSize: Size.zero,
                                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    icon: const Icon(Icons.calendar_month_rounded, size: 14),
                                    label: const Text('View Logs', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                                    onPressed: () => _openEmployeeHistoryModal(emp),
                                  ),
                                ),
                              ],
                            );
                          }),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );

    final showMobileFab = MediaQuery.sizeOf(context).width < 650 && _canImportExcel;

    return Scaffold(
      backgroundColor: isDark ? null : Colors.white,
      floatingActionButton: showMobileFab
          ? Padding(
              padding: const EdgeInsets.only(bottom: 76),
              child: FloatingActionButton.extended(
                onPressed: _openBiometricImport,
                backgroundColor: const Color(0xFF059669),
                foregroundColor: Colors.white,
                elevation: 4,
                shape: const StadiumBorder(),
                icon: const Icon(Icons.upload_rounded, size: 19),
                label: const Text(
                  'Upload dump',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                ),
              ),
            )
          : null,
      body: isDark
          ? BotanicalBackground(
              cleanDesktop: MediaQuery.sizeOf(context).width >= 900,
              showThemeToggle: false,
              child: mainBody,
            )
          : mainBody,
    );
  }

  // ================= 📱 MOBILE ATTENDANCE CARDS =================
  // The desktop table has 10 columns. On a phone that means constant
  // horizontal scrolling, so we surface the same data as readable cards.
  Widget _buildMobileAttendanceList(
    Color cardBg,
    Color cardBorder,
    Color textTitle,
    Color textSub,
    bool isDark, {
    bool shrinkWrap = false,
  }) {
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      shrinkWrap: shrinkWrap,
      physics: shrinkWrap ? const NeverScrollableScrollPhysics() : const BouncingScrollPhysics(),
      itemCount: _monthlyEmployeeSummaries.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final emp = _monthlyEmployeeSummaries[index];
        final name = (emp['full_name'] ?? 'Staff Member').toString();
        final initial = name.isNotEmpty ? name[0].toUpperCase() : 'E';
        final totalPunches = int.tryParse('${emp['total_punches'] ?? 0}') ?? 0;
        final present = int.tryParse('${emp['present_count'] ?? 0}') ?? 0;
        final lateCount = int.tryParse('${emp['late_count'] ?? 0}') ?? 0;
        final halfDay = int.tryParse('${emp['half_day_count'] ?? 0}') ?? 0;
        final totalMins = int.tryParse('${emp['total_minutes'] ?? 0}') ?? 0;
        final durationStr = '${totalMins ~/ 60}h ${totalMins % 60}m';

        return Container(
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: cardBorder),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.04),
                blurRadius: 10,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              onTap: () => _openEmployeeHistoryModal(emp),
              borderRadius: BorderRadius.circular(16),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        CircleAvatar(
                          radius: 19,
                          backgroundColor: const Color(0xFF059669).withValues(alpha: 0.15),
                          child: Text(
                            initial,
                            style: const TextStyle(
                              color: Color(0xFF10B981),
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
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
                                style: TextStyle(color: textTitle, fontSize: 14.5, fontWeight: FontWeight.bold),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${emp['emp_code'] ?? 'N/A'}',
                                style: TextStyle(color: textSub, fontSize: 11),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: const Color(0xFF6366F1).withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: const Color(0xFF6366F1).withValues(alpha: 0.25)),
                          ),
                          child: Text(
                            '$totalPunches Days',
                            style: const TextStyle(color: Color(0xFF6366F1), fontSize: 10.5, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: _buildMobileAttendanceMetric('Present', '$present', const Color(0xFF10B981), textSub, isDark),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _buildMobileAttendanceMetric('Late', '$lateCount', const Color(0xFFF59E0B), textSub, isDark),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _buildMobileAttendanceMetric('Half-Day', '$halfDay', const Color(0xFF8B5CF6), textSub, isDark),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const Icon(Icons.timer_outlined, size: 14, color: Color(0xFF0284C7)),
                        const SizedBox(width: 5),
                        Text(
                          'Worked: $durationStr',
                          style: TextStyle(color: textTitle, fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                        const Spacer(),
                        TextButton.icon(
                          onPressed: () => _openEmployeeHistoryModal(emp),
                          icon: const Icon(Icons.calendar_month_rounded, size: 15),
                          label: const Text('View Logs', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                          style: TextButton.styleFrom(
                            foregroundColor: const Color(0xFF059669),
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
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
  }

  Widget _buildMobileAttendanceMetric(String label, String value, Color color, Color textSub, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.14 : 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.22)),
      ),
      child: Column(
        children: [
          Text(value, style: TextStyle(color: color, fontSize: 16, fontWeight: FontWeight.bold)),
          const SizedBox(height: 1),
          Text(
            label,
            style: TextStyle(color: textSub, fontSize: 9.5, fontWeight: FontWeight.w600),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  Widget _buildStatPill(String title, int count, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 7, height: 7, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          Text('$title: ', style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.bold)),
          Text('$count', style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }
}
