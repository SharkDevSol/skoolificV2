import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/services/api_service.dart';
import '../../app/app_provider.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/ward_selector.dart';
import '../../models/models.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/config/app_brand.dart';
import '../../core/config/app_flavor.dart';

class PaymentsTab extends StatefulWidget {
  const PaymentsTab({super.key});
  @override
  State<PaymentsTab> createState() => _PaymentsTabState();
}

class _PaymentsTabState extends State<PaymentsTab> {
  GuardianPaymentsResponse? _response;
  bool _loading = true;
  bool _showAllMonths = false; // 3.2: toggle to show all months incl. locked

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  // 3.1: always pull LIVE data (same source as admin dashboard)
  Future<void> _fetch() async {
    final app = Provider.of<AppProvider>(context, listen: false);
    if (app.user == null || app.user!.username.isEmpty) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    // 3.5: instant switch — provider's cached response shows first
    if (_response == null && app.payments != null) {
      if (mounted) {
        setState(() {
          _response = app.payments;
          _loading = false;
        });
      }
    }
    try {
      final fresh = await ApiService().guardianPayments(app.user!.username);
      if (mounted) {
        setState(() {
          _response = fresh;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _loading = false); // keep cached data if fetch fails
      }
    }
  }


  // FIX 4: the standard monthly tuition fee (most common invoice total)
  double _monthlyFeeOf(List<MonthlyPayment> all) {
    if (all.isEmpty) return 0;
    final totals = all.map((p) => p.totalAmount).toList()..sort();
    return totals[totals.length ~/ 2]; // median fee
  }

  WardPayment? _getWardPayment(Ward? selectedWard) {
    if (_response == null || selectedWard == null) return null;
    // Match by student id first (names can have trailing spaces or different
    // casing between the login list and the payment endpoint), then fall back
    // to a normalised name comparison.
    final selectedId = selectedWard.schoolId.trim();
    if (selectedId.isNotEmpty) {
      for (final wp in _response!.wardPayments) {
        if (wp.ward.schoolId.trim() == selectedId) return wp;
      }
    }
    final target = selectedWard.studentName.trim().toLowerCase();
    for (final wp in _response!.wardPayments) {
      if (wp.ward.studentName.trim().toLowerCase() == target) return wp;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final app = Provider.of<AppProvider>(context);
    final wardPayment = _getWardPayment(app.selectedWard);
    final allPayments = wardPayment?.monthlyPayments ?? [];
    // 3.2: by default show paid + unlocked-due months; toggle shows everything
    final payments = _showAllMonths
        ? allPayments
        : allPayments.where((p) => p.isPaid || p.isOverdue || p.status != 'LOCKED').toList();
    final summary = wardPayment?.summary;
    final unpaid = summary?.unpaidInvoices ?? 0;

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return GradientBackground(
      child: RefreshIndicator(
        onRefresh: _fetch,
        child: ListView(
          padding: const EdgeInsets.only(left: 16, right: 16, top: 16, bottom: 100),
          children: [
            SectionTitle(AppLocalizations.tr(context, 'monthly_payments')),
            if (app.wards.isNotEmpty)
              const WardSelector(),

            if (_loading)
              const SkeletonCard(height: 100)
            else ...[
              if (wardPayment?.ward.isFree == true) _FreeBanner(),
              if (summary != null && summary.totalInvoices > 0)
                // FIX 4: ONE summary card — all payment data in one place
                _SummaryCard(
                  monthsPaid: summary.paidInvoices,
                  monthsUnpaid: summary.unpaidInvoices,
                  totalPaid: summary.totalPaid,
                  totalUnpaid: summary.totalBalance,
                  monthlyFee: _monthlyFeeOf(allPayments),
                ),
            ],

            // 3.2: toggle between "due months" and "all months"
            if (!_loading && allPayments.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton.icon(
                      onPressed: () => setState(() => _showAllMonths = !_showAllMonths),
                      icon: Icon(
                        _showAllMonths ? Icons.visibility_off : Icons.visibility,
                        size: 16,
                        color: AppColors.primary,
                      ),
                      label: Text(
                        _showAllMonths ? tr(context, 'hide_locked_months') : tr(context, 'show_all_months'),
                        style: const TextStyle(color: AppColors.primary, fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                  ],
                ),
              ),

            if (!_loading &&
                wardPayment?.ward.isFree != true &&
                allPayments.isEmpty &&
                (summary == null || summary.totalInvoices == 0))
              EmptyState(
                  icon: Icons.account_balance_wallet_outlined,
                  message: AppLocalizations.tr(context, 'no_payments'))
            else if (!_loading)
              ...payments.map((p) {
                final isPaid = p.isPaid;
                final locked = !isPaid && !p.isOverdue && p.status == 'LOCKED';
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: GestureDetector(
                    onTap: isPaid ? () => _showReceipt(context, p, app.selectedWard!) : null,
                    child: AppCard(
                      padding: const EdgeInsets.all(20),
                      opacity: locked ? 0.55 : 1.0,
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: isPaid
                                  ? (isDark ? AppColors.success.withOpacity(0.15) : AppColors.successSoft)
                                  : (isDark ? AppColors.accent.withOpacity(0.15) : AppColors.accentSoft),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Icon(
                              isPaid ? Icons.check_circle : (locked ? Icons.lock_outline : Icons.schedule),
                              color: isPaid ? AppColors.success : AppColors.accent,
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(p.month,
                                    style: theme.textTheme.titleMedium?.copyWith(
                                      fontSize: 16,
                                    )),
                                const SizedBox(height: 4),
                                Text(
                                  locked ? '${p.invoiceNumber} • not yet due' : p.invoiceNumber,
                                  style: TextStyle(
                                    color: theme.textTheme.bodyMedium?.color?.withOpacity(0.7),
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              // FIX 3: show the actually PAID amount on the card
                              // (matches the receipt), not just the fee amount
                              Text('${p.paidAmount.toInt()} ETB',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w900,
                                    fontSize: 16,
                                    color: theme.textTheme.bodyLarge?.color,
                                  )),
                              // T4: removed the confusing "fee: 100 ETB" label —
                              // the paid amount above matches the receipt
                              const SizedBox(height: 6),
                              StatusPill(
                                locked ? 'LOCKED' : p.status,
                                color: isPaid ? AppColors.success : AppColors.accent,
                                bg: isPaid
                                    ? (isDark ? AppColors.success.withOpacity(0.15) : AppColors.successSoft)
                                    : (isDark ? AppColors.accent.withOpacity(0.15) : AppColors.accentSoft),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }

  void _showReceipt(BuildContext context, MonthlyPayment p, Ward ward) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: Theme.of(context).scaffoldBackgroundColor,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(width: 40, height: 4, decoration: BoxDecoration(color: Colors.grey.withOpacity(0.3), borderRadius: BorderRadius.circular(2))),
              const SizedBox(height: 24),
              InteractiveViewer(
                maxScale: 3.0,
                child: FittedBox(
                  fit: BoxFit.contain,
                  child: _ReceiptWidget(p: p, ward: ward),
                ),
              ),
              const SizedBox(height: 32),
            ],
          ),
        );
      },
    );
  }
}

// 3.4: banner for fee-exempt / no-invoice wards
class _FreeBanner extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      margin: const EdgeInsets.only(bottom: 24),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: isDark ? AppColors.info.withOpacity(0.1) : const Color(0xFFE8F1FE),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.info.withOpacity(0.3)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: isDark ? AppColors.info.withOpacity(0.2) : Colors.white,
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.verified_outlined, color: AppColors.info),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr(context, 'student_is_free'),
                  style: TextStyle(
                    color: isDark ? Colors.lightBlue.shade200 : const Color(0xFF1D4ED8),
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  tr(context, 'student_is_free_detail'),
                  style: TextStyle(
                    color: isDark ? Colors.lightBlue.shade100.withOpacity(0.7) : const Color(0xFF3B82F6).withOpacity(0.8),
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}



class _ReceiptWidget extends StatelessWidget {
  final MonthlyPayment p;
  final Ward ward;

  const _ReceiptWidget({required this.p, required this.ward});

  @override
  Widget build(BuildContext context) {
    // FIX 3b: human date (dd/mm/yyyy) instead of raw ISO string
    final String date = _formatDate(
      p.payments.isNotEmpty ? (p.payments.first.date ?? '') : '',
    );
    final receiptNo = (p.receiptNumber?.isNotEmpty ?? false) ? p.receiptNumber! : '—';
    final invoiceId = p.invoiceNumber;

    // School receipt branding: HADRAAWI purple/gold, Noble teal/brown, IQRA maroon/cream
    final Color paperColor = kHadraawi ? const Color(0xFFF7F2FC) : (kNoble ? const Color(0xFFF4F7F8) : const Color(0xFFF1E6D1));
    final Color inkColor = kHadraawi ? const Color(0xFF271933) : (kNoble ? const Color(0xFF17272D) : const Color(0xFF5A3A22));
    final Color titleColor = kHadraawi ? const Color(0xFF5A1BA8) : (kNoble ? const Color(0xFF00546C) : const Color(0xFF8B0000));
    final Color accentColor = kHadraawi ? const Color(0xFFB7791F) : (kNoble ? const Color(0xFF6B3F1A) : const Color(0xFFE2C499));
    final Color figureBg = kHadraawi ? Colors.white : (kNoble ? Colors.white : const Color(0xFFF8F0DE));
    final Color figureBorder = kHadraawi ? const Color(0xFFD4C2E8) : (kNoble ? const Color(0xFFAFC3C9) : const Color(0xFFD3B68E));

    return Container(
      width: 800,
      color: paperColor,
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Image.asset(AppBrand.logo, width: 80, height: 80, fit: BoxFit.contain),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: kHadraawi
                      ? [
                          const Text('HADRAAWI ACADEMY - School Management System', textAlign: TextAlign.center, style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF3B0A78), fontFamily: 'serif')),
                          const SizedBox(height: 3),
                          Text('Jigjiga, Ethiopia', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: inkColor)),
                        ]
                      : kNoble
                      ? [
                          const Text('Noble Academy - School Management System', textAlign: TextAlign.center, style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF003B4D), fontFamily: 'serif')),
                          const SizedBox(height: 3),
                          const Text('https://www.nobleacademy963@gmail.com', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF6B3F1A), fontFamily: 'monospace')),
                          const SizedBox(height: 3),
                          Text('Mobile No.: +251933259453  -  Mobile No.: +251915705880', textAlign: TextAlign.center, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: inkColor)),
                          const SizedBox(height: 3),
                          Text('Jigjiga, Ethiopia', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: inkColor)),
                        ]                      : const [
                          Text('Dugsiga Barbaarinta Caruurta, Hoose, Dhexe & Sare Ee Iqra', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFF5A3A22), fontFamily: 'serif')),
                          Text('Iqra Kindergarten, Primary, Intermediate and Secondary School', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFF5A3A22), fontFamily: 'serif')),
                          Text('Jigjiga, Ethiopia', style: TextStyle(fontSize: 12, color: Color(0xFF5A3A22))),
                        ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(tr(context, 'cash_receipt'), style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: titleColor, fontFamily: 'serif')),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Text('DATE ', style: TextStyle(fontSize: 12, color: inkColor)),
                      Container(
                        padding: const EdgeInsets.only(bottom: 2),
                        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: inkColor))),
                        child: Text(date, style: TextStyle(fontSize: 14, color: inkColor)),
                      ),
                      const SizedBox(width: 16),
                      Text('NO. ', style: TextStyle(fontSize: 12, color: inkColor)),
                      Text(receiptNo, style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: (kNoble || kHadraawi) ? accentColor : Colors.red)),
                    ],
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 16),
          Center(child: Text('Invoice ID: $invoiceId', style: TextStyle(fontSize: 12, color: inkColor))),
          const SizedBox(height: 16),
          Divider(color: accentColor, thickness: 2),
          const SizedBox(height: 16),

          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 1,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('From', style: TextStyle(fontSize: 12, fontStyle: FontStyle.italic, color: inkColor)),
                    Text('Guardian Name / ${ward.studentName}', style: const TextStyle(fontSize: 16, color: Colors.black)),
                    const SizedBox(height: 16),
                    Text(tr(context, 'purpose_of_payment'), style: TextStyle(fontSize: 12, fontStyle: FontStyle.italic, color: inkColor)),
                    Text('Monthly Tuition Fee - ${p.month}', style: const TextStyle(fontSize: 16, color: Colors.black)),
                    const SizedBox(height: 4),
                    Text(invoiceId, style: const TextStyle(fontSize: 14, color: Colors.black54)),
                    const SizedBox(height: 16),
                    Text('Remainder', style: TextStyle(fontSize: 12, fontStyle: FontStyle.italic, color: inkColor)),
                  ],
                ),
              ),
              Container(width: 1, height: 180, color: accentColor, margin: const EdgeInsets.symmetric(horizontal: 24)),
              Expanded(
                flex: 1,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr(context, 'amount_in_words'), style: TextStyle(fontSize: 12, fontStyle: FontStyle.italic, color: inkColor)),
                    Text(tr(context, 'total_paid_value_only'), style: const TextStyle(fontSize: 16, color: Colors.black)),
                    const SizedBox(height: 16),
                    Align(alignment: Alignment.centerRight, child: Text(tr(context, 'payment_in_figures'), style: TextStyle(fontSize: 12, fontStyle: FontStyle.italic, color: inkColor))),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: figureBg,
                        border: Border.all(color: figureBorder),
                      ),
                      child: Text('${p.paidAmount.toStringAsFixed(2)}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.black)),
                    ),
                    const SizedBox(height: 24),
                    Text("Cashier's Name & Sign", style: TextStyle(fontSize: 12, fontStyle: FontStyle.italic, color: inkColor)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 32),
          Center(
            child: kHadraawi
                ? Text('HADRAAWI ACADEMY - School Management System  -  Jigjiga, Ethiopia', textAlign: TextAlign.center, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: inkColor))
                : kNoble
                ? const Column(
                    children: [
                      Text('Mobile No.: +251933259453  -  Mobile No.: +251915705880', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF00546C))),
                      SizedBox(height: 3),
                      Text('Noble Academy - School Management System  -  https://www.nobleacademy963@gmail.com', textAlign: TextAlign.center, style: TextStyle(fontSize: 10, color: Color(0xFF4C5C62))),
                    ],
                  )
                : const Text('Iqra Academy - Jigjiga, Ethiopia - 0705377079', style: TextStyle(fontSize: 10, color: Color(0xFF5A3A22))),
          ),
        ],
      ),
    );
  }

  String _formatDate(String iso) {
    if (iso.isEmpty) return '—';
    try {
      final dt = DateTime.parse(iso);
      return '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}';
    } catch (_) {
      return iso;
    }
  }
}


/// FIX 4: one card with ALL payment totals in one place
class _SummaryCard extends StatelessWidget {
  final int monthsPaid;
  final int monthsUnpaid;
  final double totalPaid;
  final double totalUnpaid;
  final double monthlyFee;

  const _SummaryCard({
    required this.monthsPaid,
    required this.monthsUnpaid,
    required this.totalPaid,
    required this.totalUnpaid,
    required this.monthlyFee,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final allClear = monthsUnpaid == 0;

    Widget stat(IconData icon, Color color, String label, String value, {Color? bg}) {
      return Expanded(
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: bg ?? color.withOpacity(0.12), shape: BoxShape.circle),
              child: Icon(icon, color: color, size: 18),
            ),
            const SizedBox(height: 8),
            Text(value,
                style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900, fontSize: 15)),
            const SizedBox(height: 2),
            Text(label,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(fontSize: 10)),
          ],
        ),
      );
    }

    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.receipt_long, color: AppColors.primary, size: 20),
              const SizedBox(width: 8),
              Text(tr(context, 'monthly_payments'),
                  style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
              const Spacer(),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              stat(Icons.calendar_today, AppColors.success, tr(context, 'months_paid'), '$monthsPaid'),
              stat(Icons.event_busy, AppColors.danger, tr(context, 'months_unpaid'), '$monthsUnpaid'),
            ],
          ),
          const Divider(height: 20),
          Row(
            children: [
              stat(Icons.payments, AppColors.success, tr(context, 'total_paid_amount'),
                  '${totalPaid.toInt()} ETB'),
              stat(Icons.account_balance_wallet, allClear ? AppColors.success : AppColors.danger,
                  tr(context, 'amount_unpaid'), '${totalUnpaid.toInt()} ETB'),
            ],
          ),
          if (allClear)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.check_circle, color: AppColors.success, size: 14),
                  const SizedBox(width: 4),
                  Text(tr(context, 'all_paid'),
                      style: TextStyle(color: AppColors.success, fontSize: 11, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
