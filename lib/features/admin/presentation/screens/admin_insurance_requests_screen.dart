import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../../../../app/theme/app_tokens.dart';
import 'package:intl/intl.dart';

import '../../../../core/services/cloud_functions_service.dart';
import '../../../../app/theme/app_colors.dart';

class AdminInsuranceRequestsScreen extends StatefulWidget {
  const AdminInsuranceRequestsScreen({super.key});

  @override
  State<AdminInsuranceRequestsScreen> createState() =>
      _AdminInsuranceRequestsScreenState();
}

class _AdminInsuranceRequestsScreenState
    extends State<AdminInsuranceRequestsScreen> {
  List<Map<String, dynamic>> _requests = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }

    try {
      final snap = await FirebaseFirestore.instance
          .collection('insurance_change_requests')
          .orderBy('createdAt', descending: true)
          .get();

      final requests = snap.docs
          .map((doc) => <String, dynamic>{...doc.data(), 'id': doc.id})
          .toList();

      if (mounted) {
        setState(() {
          _requests = requests;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Impossible de charger les demandes: $e';
          _loading = false;
        });
      }
    }
  }

  Future<void> _approve(Map<String, dynamic> request) async {
    final requestId = request['id'] as String;
    final oldNumber = request['oldInsuranceNumber'] as String? ?? '';
    final newNumber = request['requestedInsuranceNumber'] as String? ?? '';

    final confirm = await _showConfirmDialog(
      title: 'Approuver la demande',
      message:
          'Approuver le changement de numéro d\'assurance :\n'
          '$oldNumber → $newNumber\n\n'
          'Cette action mettra à jour le profil de l\'utilisateur.',
      confirmLabel: 'Approuver',
      confirmColor: AppColors.success,
    );
    if (!confirm) return;

    try {
      await CloudFunctionsService.instance.approveInsuranceChange(
        requestId: requestId,
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Demande approuvée par backend. Profil mis à jour.'),
            backgroundColor: AppColors.success,
          ),
        );
        _load();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erreur lors de l\'approbation: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  Future<void> _reject(Map<String, dynamic> request) async {
    final requestId = request['id'] as String;

    final reasonController = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      animationStyle: AppMotion.overlay(context),
      builder: (ctx) => AlertDialog(
        title: const Text('Refuser la demande'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Saisissez le motif du refus. Ce commentaire sera enregistré.',
            ),
            const SizedBox(height: 16),
            TextField(
              controller: reasonController,
              maxLines: 3,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'Ex: Documents invalides, doublons détectés…',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(null),
            child: const Text('Annuler'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () =>
                Navigator.of(ctx).pop(reasonController.text.trim()),
            child: const Text('Confirmer le refus'),
          ),
        ],
      ),
    );
    reasonController.dispose();

    if (reason == null || reason.isEmpty || !mounted) return;

    try {
      await CloudFunctionsService.instance.rejectInsuranceChange(
        requestId: requestId,
        adminComment: reason,
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Demande refusée par backend.'),
            backgroundColor: AppColors.warning,
          ),
        );
        _load();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erreur lors du refus: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  Future<bool> _showConfirmDialog({
    required String title,
    required String message,
    required String confirmLabel,
    required Color confirmColor,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      animationStyle: AppMotion.overlay(context),
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(backgroundColor: confirmColor),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    return result == true;
  }

  @override
  Widget build(BuildContext context) {
    final pending = _requests.where((r) => r['status'] == 'pending').toList();
    final reviewed = _requests.where((r) => r['status'] != 'pending').toList();

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text(
          'Demandes de modification assurance',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Actualiser',
            onPressed: _load,
          ),
        ],
      ),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
            ? _ErrorView(message: _error!, onRetry: _load)
            : RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
                  children: [
                    _SectionHeader(
                      title: 'En attente',
                      count: pending.length,
                      color: AppColors.warning,
                    ),
                    const SizedBox(height: 10),
                    if (pending.isEmpty)
                      _EmptySection(message: 'Aucune demande en attente.')
                    else
                      ...pending.map(
                        (r) => Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: _RequestCard(
                            data: r,
                            onApprove: () => _approve(r),
                            onReject: () => _reject(r),
                          ),
                        ),
                      ),
                    const SizedBox(height: 20),
                    _SectionHeader(
                      title: 'Traitées',
                      count: reviewed.length,
                      color: AppColors.trustBlue,
                    ),
                    const SizedBox(height: 10),
                    if (reviewed.isEmpty)
                      _EmptySection(message: 'Aucune demande traitée.')
                    else
                      ...reviewed.map(
                        (r) => Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: _RequestCard(data: r),
                        ),
                      ),
                  ],
                ),
              ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    required this.count,
    required this.color,
  });

  final String title;
  final int count;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: AppColors.midnightNavy,
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: color.withValues(alpha: 0.3)),
          ),
          child: Text(
            '$count',
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: color,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ],
    );
  }
}

class _EmptySection extends StatelessWidget {
  const _EmptySection({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.border),
      ),
      child: Center(
        child: Text(
          message,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: AppColors.textMuted,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _RequestCard extends StatelessWidget {
  const _RequestCard({required this.data, this.onApprove, this.onReject});

  final Map<String, dynamic> data;
  final VoidCallback? onApprove;
  final VoidCallback? onReject;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = data['status'] as String? ?? 'pending';
    final isPending = status == 'pending';
    final isApproved = status == 'approved';

    final statusColor = isPending
        ? AppColors.warning
        : isApproved
        ? AppColors.success
        : AppColors.error;
    final statusBg = isPending
        ? AppColors.warningLight
        : isApproved
        ? AppColors.successLight
        : const Color(0xFFFEF2F2);
    final statusLabel = isPending
        ? 'En attente'
        : isApproved
        ? 'Approuvée'
        : 'Refusée';

    final userFullName = data['userFullName'] as String? ?? '--';
    final userEmail = data['userEmail'] as String? ?? '--';
    final oldNumber = data['oldInsuranceNumber'] as String? ?? '--';
    final newNumber = data['requestedInsuranceNumber'] as String? ?? '--';
    final reason = data['reason'] as String? ?? '';
    final createdAt = _fmtTimestamp(data['createdAt']);
    final reviewedAt = _fmtTimestamp(data['reviewedAt']);
    final reviewedBy = data['reviewedBy'] as String? ?? '';

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.border),
        boxShadow: [
          BoxShadow(
            color: AppColors.midnightNavy.withValues(alpha: 0.04),
            blurRadius: 18,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        userFullName,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: AppColors.midnightNavy,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        userEmail,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: statusBg,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: statusColor.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Text(
                    statusLabel,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: statusColor,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.background,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                children: [
                  _DataRow(
                    icon: Icons.tag_outlined,
                    label: 'Numéro actuel',
                    value: oldNumber,
                    valueColor: AppColors.midnightNavy,
                  ),
                  const SizedBox(height: 8),
                  _DataRow(
                    icon: Icons.swap_horiz_outlined,
                    label: 'Nouveau numéro',
                    value: newNumber,
                    valueColor: AppColors.trustBlue,
                  ),
                  if (reason.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    _DataRow(
                      icon: Icons.notes_outlined,
                      label: 'Motif',
                      value: reason,
                      valueColor: AppColors.textMuted,
                    ),
                  ],
                  const SizedBox(height: 8),
                  _DataRow(
                    icon: Icons.schedule_outlined,
                    label: 'Demandé le',
                    value: createdAt,
                    valueColor: AppColors.textMuted,
                  ),
                  if (!isPending && reviewedAt.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    _DataRow(
                      icon: Icons.check_circle_outline,
                      label: 'Traité le',
                      value: reviewedAt,
                      valueColor: AppColors.textMuted,
                    ),
                  ],
                  if (!isPending && reviewedBy.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    _DataRow(
                      icon: Icons.admin_panel_settings_outlined,
                      label: 'Traité par',
                      value: reviewedBy,
                      valueColor: AppColors.textMuted,
                    ),
                  ],
                ],
              ),
            ),
            if (isPending) ...[
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: onReject,
                      icon: const Icon(Icons.close_rounded, size: 16),
                      label: const Text('Refuser'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.error,
                        side: BorderSide(
                          color: AppColors.error.withValues(alpha: 0.4),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: onApprove,
                      icon: const Icon(Icons.check_rounded, size: 16),
                      label: const Text('Approuver'),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.success,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  static String _fmtTimestamp(dynamic raw) {
    if (raw == null) return '';
    if (raw is String) {
      final dt = DateTime.tryParse(raw);
      if (dt == null) return raw;
      return DateFormat('dd/MM/yyyy HH:mm').format(dt);
    }
    try {
      final dt = (raw as dynamic).toDate() as DateTime;
      return DateFormat('dd/MM/yyyy HH:mm').format(dt);
    } catch (_) {
      return '';
    }
  }
}

class _DataRow extends StatelessWidget {
  const _DataRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.valueColor,
  });

  final IconData icon;
  final String label;
  final String value;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 15, color: AppColors.textMuted),
        const SizedBox(width: 8),
        Text(
          '$label : ',
          style: theme.textTheme.bodySmall?.copyWith(
            color: AppColors.textMuted,
            fontWeight: FontWeight.w600,
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: theme.textTheme.bodySmall?.copyWith(
              color: valueColor,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, size: 54, color: Colors.red.shade300),
            const SizedBox(height: 16),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 22),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Réessayer'),
            ),
          ],
        ),
      ),
    );
  }
}
