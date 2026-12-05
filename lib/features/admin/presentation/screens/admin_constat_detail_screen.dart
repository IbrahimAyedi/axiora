import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../../../../app/theme/app_tokens.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../../app/router/route_names.dart';
import '../../../../core/models/document_scan.dart';
import '../../../../core/services/cloud_functions_service.dart';
import '../../../../core/widgets/auth_aware_image.dart';
import '../../../../core/widgets/constat_evidence_image.dart';
import '../../../constat/presentation/widgets/cost_estimation_summary.dart';
import '../../../../app/theme/app_colors.dart';

class AdminConstatDetailScreen extends StatefulWidget {
  const AdminConstatDetailScreen({required this.constatId, super.key});

  final String constatId;

  @override
  State<AdminConstatDetailScreen> createState() =>
      _AdminConstatDetailScreenState();
}

class _AdminConstatDetailScreenState extends State<AdminConstatDetailScreen> {
  Map<String, dynamic>? _data;
  List<DocumentScan> _photoScans = const [];
  bool _loading = true;
  String? _error;
  bool _approving = false;
  bool _rejecting = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
      _photoScans = const [];
    });

    try {
      final doc = await FirebaseFirestore.instance
          .collection('approved_constats')
          .doc(widget.constatId)
          .get();

      if (!doc.exists) {
        if (mounted) {
          setState(() {
            _error = 'Constat introuvable dans approved_constats.';
            _loading = false;
          });
        }
        return;
      }

      if (mounted) {
        setState(() {
          _data = <String, dynamic>{...doc.data()!, 'id': doc.id};
          _loading = false;
        });
        _loadPhotoScansIfNeeded();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Impossible de charger le constat: $e';
          _loading = false;
        });
      }
    }
  }

  Future<void> _loadPhotoScansIfNeeded() async {
    final data = _data;
    if (data == null) return;

    final fromSnapshot = _DetailBody.buildScans(data['photoScansSnapshot']);
    if (fromSnapshot.isNotEmpty) {
      if (mounted) setState(() => _photoScans = fromSnapshot);
      return;
    }

    final ownerUid = data['ownerUid'] as String?;
    final rawIds = data['photoScanIds'];
    final scanIds = rawIds is List
        ? rawIds
              .whereType<Object>()
              .map((e) => e.toString())
              .where((s) => s.isNotEmpty)
              .toList()
        : <String>[];

    if (ownerUid == null || ownerUid.isEmpty || scanIds.isEmpty) return;

    debugPrint(
      '[AdminPhotos] photoScansSnapshot missing - fetching '
      '${scanIds.length} scan(s) from users/$ownerUid/scans/',
    );

    try {
      final scans = <DocumentScan>[];
      for (final scanId in scanIds) {
        try {
          final doc = await FirebaseFirestore.instance
              .collection('users')
              .doc(ownerUid)
              .collection('scans')
              .doc(scanId)
              .get();
          if (doc.exists) {
            scans.add(
              DocumentScan.fromJson(<String, dynamic>{
                'id': doc.id,
                ...doc.data()!,
              }),
            );
          }
        } catch (e) {
          debugPrint('[AdminPhotos] Could not load scan $scanId: $e');
        }
      }
      debugPrint(
        '[AdminPhotos] Loaded ${scans.length} scan(s) from owner subcollection',
      );
      if (mounted) setState(() => _photoScans = scans);
    } catch (e) {
      debugPrint('[AdminPhotos] Error loading scans: $e');
    }
  }

  Future<void> _approveConstat() async {
    final data = _data;
    if (data == null) return;

    final constatId = widget.constatId;

    setState(() => _approving = true);

    try {
      await CloudFunctionsService.instance.adminDecision(
        constatId: constatId,
        decision: 'approved',
      );

      debugPrint('[AdminApproval] Backend callable succeeded for $constatId');

      // Reload data to reflect backend updates
      await _load();

      if (mounted) {
        setState(() => _approving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Constat approved by backend. Notifications sent.'),
            backgroundColor: AppColors.success,
          ),
        );
      }
    } catch (e) {
      debugPrint('[AdminApproval] ERROR: $e');
      if (mounted) {
        setState(() => _approving = false);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Approval failed: $e')));
      }
    }
  }

  Future<void> _showRejectDialog() async {
    final reasonController = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      animationStyle: AppMotion.overlay(context),
      builder: (ctx) => AlertDialog(
        title: const Text('Motif de rejet'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Saisissez le motif du rejet. Ce commentaire sera enregistré avec le dossier.',
            ),
            const SizedBox(height: 16),
            TextField(
              controller: reasonController,
              maxLines: 3,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'Ex: Documents incomplets, informations incorrectes…',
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
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () =>
                Navigator.of(ctx).pop(reasonController.text.trim()),
            child: const Text('Confirmer le rejet'),
          ),
        ],
      ),
    );
    reasonController.dispose();

    if (reason == null || reason.isEmpty || !mounted) return;
    await _rejectConstat(reason);
  }

  Future<void> _rejectConstat(String reason) async {
    final data = _data;
    if (data == null) return;

    final constatId = widget.constatId;

    setState(() => _rejecting = true);

    try {
      await CloudFunctionsService.instance.adminDecision(
        constatId: constatId,
        decision: 'rejected',
        comment: reason,
      );

      debugPrint('[AdminRejection] Backend callable succeeded for $constatId');

      // Reload data to reflect backend updates
      await _load();

      if (mounted) {
        setState(() => _rejecting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Constat rejected by backend. Notifications sent.'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } catch (e) {
      debugPrint('[AdminRejection] ERROR: $e');
      if (mounted) {
        setState(() => _rejecting = false);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Rejection failed: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _data?['referenceNumber'] as String? ?? 'Détail du constat',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            Text(
              'Revue expert admin',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: AppColors.textMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
            ? _ErrorView(
                message: _error!,
                onBack: () => context.go(RouteNames.adminDashboardPath),
              )
            : _DetailBody(
                data: _data!,
                photoScans: _photoScans,
                onApprove: _approveConstat,
                isApproving: _approving,
                onReject: _showRejectDialog,
                isRejecting: _rejecting,
              ),
      ),
    );
  }
}

class _DetailBody extends StatelessWidget {
  const _DetailBody({
    required this.data,
    required this.photoScans,
    required this.onApprove,
    required this.isApproving,
    required this.onReject,
    required this.isRejecting,
  });

  final Map<String, dynamic> data;
  final List<DocumentScan> photoScans;
  final VoidCallback onApprove;
  final bool isApproving;
  final VoidCallback onReject;
  final bool isRejecting;

  @override
  Widget build(BuildContext context) {
    final referenceNumber = _read(data['referenceNumber'], fallback: '--');
    final approvalStatus = _read(data['approvalStatus'], fallback: 'accepted');
    final createdAt = _fmt(data['createdAt'] as String?);
    final submittedAt = _fmt(data['submittedAt'] as String?);
    final acceptedAt = _fmt(data['approvalRespondedAt'] as String?);
    final mirroredAt = _fmt(data['mirroredAt'] as String?);
    final notes = _read(data['notes']);
    final photoScanIds = _strList(data['photoScanIds']);

    final driverSnapshot = _asMap(data['driverSnapshot']);
    final vehicleSnapshot = _asMap(data['vehicleSnapshot']);
    final insuranceSnapshot =
        _asMap(data['partyAInsuranceSnapshot']) ??
        _asMap(data['insuranceSnapshot']);
    final partyBTargetInsuranceSnapshot = _asMap(
      data['partyBTargetInsuranceSnapshot'],
    );
    final partyBDriverSnapshot = _asMap(data['partyBDriverSnapshot']);
    final partyBVehicleSnapshot = _asMap(data['partyBVehicleSnapshot']);
    final partyBInsuranceSnapshot = _asMap(data['partyBInsuranceSnapshot']);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ReviewHeader(
            referenceNumber: referenceNumber,
            approvalStatus: approvalStatus,
            acceptedAt: acceptedAt,
            adminReviewStatus: data['adminReviewStatus'] as String?,
            adminReviewComment: data['adminReviewComment'] as String?,
          ),
          const SizedBox(height: 16),
          _ExpertCard(
            title: "Résumé de l'accident",
            icon: Icons.assignment_outlined,
            child: _InfoGrid(
              rows: [
                _InfoRowData(
                  'Date et heure',
                  _fmt(data['accidentDateTime'] as String?),
                ),
                _InfoRowData('Lieu', _read(data['accidentLocation'])),
                _InfoRowData(
                  'Description',
                  _read(data['accidentDescription']),
                  wide: true,
                ),
                if (notes != '--')
                  _InfoRowData('Notes dégâts', notes, wide: true),
                _InfoRowData('Créé le', createdAt),
                if (submittedAt != '--') _InfoRowData('Soumis le', submittedAt),
                _InfoRowData('Accepté le', acceptedAt),
                _InfoRowData('Copié admin', mirroredAt),
              ],
            ),
          ),
          const SizedBox(height: 14),
          _ExpertCard(
            title: 'Conducteur A',
            subtitle: 'Initiateur du constat',
            icon: Icons.person_outline,
            accent: AppColors.trustBlue,
            child: _DriverSection(
              driver: driverSnapshot,
              insurance: insuranceSnapshot,
              targetInsurance: partyBTargetInsuranceSnapshot,
            ),
          ),
          const SizedBox(height: 14),
          _ExpertCard(
            title: 'Conducteur B',
            subtitle: 'Deuxième partie',
            icon: Icons.person_add_alt_1_outlined,
            accent: AppColors.success,
            child: _DriverSection(
              driver: partyBDriverSnapshot,
              insurance: partyBInsuranceSnapshot,
            ),
          ),
          const SizedBox(height: 14),
          _ExpertCard(
            title: 'Véhicules',
            icon: Icons.directions_car_outlined,
            child: _VehiclesSection(
              vehicleA: vehicleSnapshot,
              vehicleB: partyBVehicleSnapshot,
            ),
          ),
          const SizedBox(height: 14),
          _ExpertCard(
            title: 'Photos des dégâts',
            icon: Icons.photo_library_outlined,
            accent: AppColors.warning,
            child: _PhotosDamageSection(
              photoScans: photoScans,
              photoScanIds: photoScanIds,
            ),
          ),
          const SizedBox(height: 14),
          _ExpertCard(
            title: 'Analyse IA / Coût estimé',
            icon: Icons.analytics_outlined,
            accent: AppColors.success,
            child: _AnalysisCostSection(photoScans: photoScans),
          ),
          const SizedBox(height: 14),
          _ExpertCard(
            title: 'Décision admin',
            icon: Icons.verified_user_outlined,
            accent: AppColors.trustBlue,
            child: _DecisionSection(
              approvalStatus: approvalStatus,
              requestedInsurance:
                  data['approvalRequestedToInsuranceNumber'] as String?,
              requestedAt: _fmt(data['approvalRequestedAt'] as String?),
              ownerUid: data['ownerUid'] as String?,
              approverUid: data['approverUid'] as String?,
              adminReviewStatus: data['adminReviewStatus'] as String?,
              adminReviewComment: data['adminReviewComment'] as String?,
              adminReviewedAt: _fmt(data['adminReviewedAt'] as String?),
              adminReviewedByUid: data['adminReviewedByUid'] as String?,
              onApprove: onApprove,
              isApproving: isApproving,
              onReject: onReject,
              isRejecting: isRejecting,
            ),
          ),
        ],
      ),
    );
  }

  static Map<String, dynamic>? _asMap(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) {
      return value.map((key, val) => MapEntry(key.toString(), val));
    }
    return null;
  }

  static List<String> _strList(dynamic value) {
    if (value is List) return value.map((e) => e.toString()).toList();
    return const [];
  }

  static List<DocumentScan> buildScans(dynamic raw) {
    if (raw is! List || raw.isEmpty) return const [];
    return raw
        .whereType<Map>()
        .map((scan) {
          try {
            return DocumentScan.fromJson(
              scan.map((key, value) => MapEntry(key.toString(), value)),
            );
          } catch (_) {
            return null;
          }
        })
        .whereType<DocumentScan>()
        .toList();
  }

  static String _read(Object? value, {String fallback = '--'}) {
    final text = value?.toString().trim();
    return text == null || text.isEmpty ? fallback : text;
  }

  static String _snap(Map<String, dynamic>? snapshot, String key) {
    return _read(snapshot?[key]);
  }

  static String _fmt(String? raw) {
    if (raw == null || raw.isEmpty) return '--';
    final date = DateTime.tryParse(raw);
    if (date == null) return raw;
    return DateFormat('yyyy-MM-dd HH:mm').format(date);
  }
}

class _ReviewHeader extends StatelessWidget {
  const _ReviewHeader({
    required this.referenceNumber,
    required this.approvalStatus,
    required this.acceptedAt,
    required this.adminReviewStatus,
    this.adminReviewComment,
  });

  final String referenceNumber;
  final String approvalStatus;
  final String acceptedAt;
  final String? adminReviewStatus;
  final String? adminReviewComment;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isAdminApproved = adminReviewStatus == 'approved';
    final isAdminRejected = adminReviewStatus == 'rejected';

    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: AppColors.border),
        boxShadow: [
          BoxShadow(
            color: AppColors.midnightNavy.withValues(alpha: 0.06),
            blurRadius: 24,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: AppColors.infoLight,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: const Icon(
                  Icons.policy_outlined,
                  color: AppColors.trustBlue,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      referenceNumber,
                      style: theme.textTheme.titleLarge?.copyWith(
                        color: AppColors.midnightNavy,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Dossier accepté par les parties - revue finale',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: AppColors.textMuted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _StatusPill(
                label: approvalStatus,
                color: AppColors.success,
                background: AppColors.successLight,
              ),
              _StatusPill(
                label: isAdminApproved
                    ? 'Approuvé admin'
                    : isAdminRejected
                    ? 'Rejeté admin'
                    : 'À vérifier',
                color: isAdminApproved
                    ? AppColors.success
                    : isAdminRejected
                    ? Colors.red
                    : AppColors.warning,
                background: isAdminApproved
                    ? AppColors.successLight
                    : isAdminRejected
                    ? AppColors.errorLight
                    : AppColors.warningLight,
              ),
              if (acceptedAt != '--')
                _StatusPill(
                  label: 'Accepté le $acceptedAt',
                  color: AppColors.trustBlue,
                  background: AppColors.infoLight,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ExpertCard extends StatelessWidget {
  const _ExpertCard({
    required this.title,
    required this.icon,
    required this.child,
    this.subtitle,
    this.accent = AppColors.trustBlue,
  });

  final String title;
  final String? subtitle;
  final IconData icon;
  final Widget child;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.11),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(icon, color: accent, size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: AppColors.midnightNavy,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: AppColors.textMuted,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          child,
        ],
      ),
    );
  }
}

class _InfoRowData {
  const _InfoRowData(this.label, this.value, {this.wide = false});

  final String label;
  final String value;
  final bool wide;
}

class _InfoGrid extends StatelessWidget {
  const _InfoGrid({required this.rows});

  final List<_InfoRowData> rows;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final twoColumns = constraints.maxWidth >= 560;
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: rows.map((row) {
            final width = !twoColumns || row.wide
                ? constraints.maxWidth
                : (constraints.maxWidth - 10) / 2;
            return SizedBox(
              width: width,
              child: _InfoTile(row: row),
            );
          }).toList(),
        );
      },
    );
  }
}

class _InfoTile extends StatelessWidget {
  const _InfoTile({required this.row});

  final _InfoRowData row;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            row.label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: AppColors.textMuted,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            row.value,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: AppColors.midnightNavy,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _DriverSection extends StatelessWidget {
  const _DriverSection({
    required this.driver,
    required this.insurance,
    this.targetInsurance,
  });

  final Map<String, dynamic>? driver;
  final Map<String, dynamic>? insurance;
  final Map<String, dynamic>? targetInsurance;

  @override
  Widget build(BuildContext context) {
    final rows = [
      _InfoRowData('Nom complet', _DetailBody._snap(driver, 'fullName')),
      _InfoRowData('Permis', _DetailBody._snap(driver, 'licenseNumber')),
      _InfoRowData(
        'CIN / Identifiant',
        _DetailBody._snap(driver, 'nationalId'),
      ),
      _InfoRowData('Téléphone', _DetailBody._snap(driver, 'phoneNumber')),
      _InfoRowData(
        'Assurance',
        _DetailBody._snap(insurance, 'insuranceNumber'),
      ),
      _InfoRowData('Compagnie', _DetailBody._snap(insurance, 'companyName')),
      _InfoRowData(
        'Titulaire police',
        _DetailBody._snap(insurance, 'policyHolderName'),
      ),
      _InfoRowData('Type police', _DetailBody._snap(insurance, 'policyType')),
      if (targetInsurance != null)
        _InfoRowData(
          'Assurance cible partie B',
          _DetailBody._snap(targetInsurance, 'insuranceNumber'),
          wide: true,
        ),
    ];

    return _InfoGrid(rows: rows);
  }
}

class _VehiclesSection extends StatelessWidget {
  const _VehiclesSection({required this.vehicleA, required this.vehicleB});

  final Map<String, dynamic>? vehicleA;
  final Map<String, dynamic>? vehicleB;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 620;
        final panels = [
          _VehiclePanel(
            label: 'Véhicule A',
            vehicle: vehicleA,
            color: AppColors.trustBlue,
          ),
          _VehiclePanel(
            label: 'Véhicule B',
            vehicle: vehicleB,
            color: AppColors.success,
          ),
        ];

        if (isWide) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: panels[0]),
              const SizedBox(width: 12),
              Expanded(child: panels[1]),
            ],
          );
        }

        return Column(
          children: [panels[0], const SizedBox(height: 12), panels[1]],
        );
      },
    );
  }
}

class _VehiclePanel extends StatelessWidget {
  const _VehiclePanel({
    required this.label,
    required this.vehicle,
    required this.color,
  });

  final String label;
  final Map<String, dynamic>? vehicle;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _KeyValue(
            'Immatriculation',
            _DetailBody._snap(vehicle, 'plateNumber'),
          ),
          _KeyValue('Marque', _DetailBody._snap(vehicle, 'brand')),
          _KeyValue('Modèle', _DetailBody._snap(vehicle, 'model')),
          _KeyValue('VIN', _DetailBody._snap(vehicle, 'vin')),
        ],
      ),
    );
  }
}

class _PhotosDamageSection extends StatelessWidget {
  const _PhotosDamageSection({
    required this.photoScans,
    required this.photoScanIds,
  });

  final List<DocumentScan> photoScans;
  final List<String> photoScanIds;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (photoScans.isNotEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${photoScans.length} photo(s) jointe(s)',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: AppColors.midnightNavy,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: photoScans
                .map((scan) => _AdminPhotoThumbnail(scan: scan))
                .toList(),
          ),
        ],
      );
    }

    if (photoScanIds.isEmpty) {
      return const _MutedNotice(
        icon: Icons.photo_outlined,
        text: "Aucune photo de dégâts n'est liée à ce constat.",
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _MutedNotice(
          icon: Icons.info_outline,
          text: 'Aperçu indisponible pour ce constat plus ancien.',
        ),
        const SizedBox(height: 10),
        ...photoScanIds.map(
          (id) => Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: _KeyValue('Photo', id),
          ),
        ),
      ],
    );
  }
}

class _AnalysisCostSection extends StatelessWidget {
  const _AnalysisCostSection({required this.photoScans});

  final List<DocumentScan> photoScans;

  @override
  Widget build(BuildContext context) {
    if (!CostEstimationSummary.hasData(photoScans)) {
      return const _MutedNotice(
        icon: Icons.analytics_outlined,
        text: "Aucune estimation IA exploitable n'est disponible.",
      );
    }

    return CostEstimationSummary(photoScans: photoScans);
  }
}

class _DecisionSection extends StatelessWidget {
  const _DecisionSection({
    required this.approvalStatus,
    required this.requestedInsurance,
    required this.requestedAt,
    required this.ownerUid,
    required this.approverUid,
    required this.adminReviewStatus,
    this.adminReviewComment,
    required this.adminReviewedAt,
    required this.adminReviewedByUid,
    required this.onApprove,
    required this.isApproving,
    required this.onReject,
    required this.isRejecting,
  });

  final String approvalStatus;
  final String? requestedInsurance;
  final String requestedAt;
  final String? ownerUid;
  final String? approverUid;
  final String? adminReviewStatus;
  final String? adminReviewComment;
  final String adminReviewedAt;
  final String? adminReviewedByUid;
  final VoidCallback onApprove;
  final bool isApproving;
  final VoidCallback onReject;
  final bool isRejecting;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _InfoGrid(
          rows: [
            _InfoRowData('Statut parties', approvalStatus),
            _InfoRowData(
              'Assurance demandée',
              _DetailBody._read(requestedInsurance),
            ),
            _InfoRowData('Demande envoyée', requestedAt),
          ],
        ),
        const SizedBox(height: 16),
        _AdminActionSection(
          adminReviewStatus: adminReviewStatus,
          adminReviewComment: adminReviewComment,
          adminReviewedAt: adminReviewedAt,
          adminReviewedByUid: adminReviewedByUid,
          onApprove: onApprove,
          isApproving: isApproving,
          onReject: onReject,
          isRejecting: isRejecting,
        ),
      ],
    );
  }
}

class _AdminActionSection extends StatelessWidget {
  const _AdminActionSection({
    required this.adminReviewStatus,
    this.adminReviewComment,
    required this.adminReviewedAt,
    required this.adminReviewedByUid,
    required this.onApprove,
    required this.isApproving,
    required this.onReject,
    required this.isRejecting,
  });

  final String? adminReviewStatus;
  final String? adminReviewComment;
  final String adminReviewedAt;
  final String? adminReviewedByUid;
  final VoidCallback onApprove;
  final bool isApproving;
  final VoidCallback onReject;
  final bool isRejecting;

  bool get _isApproved => adminReviewStatus == 'approved';
  bool get _isRejected => adminReviewStatus == 'rejected';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (_isApproved) {
      return _DecisionBanner(
        icon: Icons.verified_rounded,
        color: AppColors.success,
        background: AppColors.successLight,
        title: 'Constat approuvé',
        subtitle: adminReviewedAt != '--'
            ? 'Approuvé le $adminReviewedAt'
            : null,
        byUid: adminReviewedByUid,
        theme: theme,
      );
    }

    if (_isRejected) {
      return _DecisionBanner(
        icon: Icons.cancel_rounded,
        color: Colors.red,
        background: AppColors.errorLight,
        title: 'Constat rejeté',
        subtitle: adminReviewedAt != '--' ? 'Rejeté le $adminReviewedAt' : null,
        byUid: adminReviewedByUid,
        comment: adminReviewComment,
        theme: theme,
      );
    }

    // Pending decision — show both Approve and Reject buttons.
    final busy = isApproving || isRejecting;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.midnightNavy,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 17, horizontal: 18),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
            ),
          ),
          onPressed: busy ? null : onApprove,
          icon: isApproving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Icon(Icons.verified_outlined),
          label: Text(
            isApproving ? 'Approbation…' : 'Approuver le constat',
            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15),
          ),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.red,
            side: const BorderSide(color: Colors.red),
            padding: const EdgeInsets.symmetric(vertical: 17, horizontal: 18),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
            ),
          ),
          onPressed: busy ? null : onReject,
          icon: isRejecting
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.red,
                  ),
                )
              : const Icon(Icons.cancel_outlined),
          label: Text(
            isRejecting ? 'Rejet…' : 'Rejeter le constat',
            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15),
          ),
        ),
      ],
    );
  }
}

class _DecisionBanner extends StatelessWidget {
  const _DecisionBanner({
    required this.icon,
    required this.color,
    required this.background,
    required this.title,
    required this.theme,
    this.subtitle,
    this.byUid,
    this.comment,
  });

  final IconData icon;
  final Color color;
  final Color background;
  final String title;
  final String? subtitle;
  final String? byUid;
  final String? comment;
  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: color.withValues(alpha: 0.22)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(icon, color: color),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                if (subtitle != null)
                  Text(
                    subtitle!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: color,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                if (byUid != null && byUid!.isNotEmpty)
                  Text(
                    'Par $byUid',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.textMuted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                if (comment != null && comment!.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Motif : $comment',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.textMuted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AdminPhotoThumbnail extends StatelessWidget {
  const _AdminPhotoThumbnail({required this.scan});

  final DocumentScan scan;

  @override
  Widget build(BuildContext context) {
    final url = scan.thumbnailUrl?.isNotEmpty == true
        ? scan.thumbnailUrl!
        : scan.fileUrl;

    return Container(
      width: 104,
      height: 104,
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.border),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(17),
        child: scan.evidence != null
            ? ConstatEvidenceImage(scan: scan)
            : url != null && url.isNotEmpty
            ? AuthAwareImage(
                url: url,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const _PhotoPlaceholder(),
              )
            : const _PhotoPlaceholder(),
      ),
    );
  }
}

class _PhotoPlaceholder extends StatelessWidget {
  const _PhotoPlaceholder();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Icon(
        Icons.broken_image_outlined,
        color: AppColors.textMuted,
        size: 30,
      ),
    );
  }
}

class _KeyValue extends StatelessWidget {
  const _KeyValue(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 118,
            child: Text(
              label,
              style: theme.textTheme.labelMedium?.copyWith(
                color: AppColors.textMuted,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              value,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: AppColors.midnightNavy,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.label,
    required this.color,
    required this.background,
  });

  final String label;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.22)),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: color,
          fontWeight: FontWeight.w900,
        ),
      ),
    );
  }
}

class _MutedNotice extends StatelessWidget {
  const _MutedNotice({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: AppColors.textMuted),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: AppColors.textMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, required this.onBack});

  final String message;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(26),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline, size: 54, color: Colors.red.shade300),
              const SizedBox(height: 16),
              Text(
                message,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: AppColors.midnightNavy,
                ),
              ),
              const SizedBox(height: 22),
              FilledButton.icon(
                onPressed: onBack,
                icon: const Icon(Icons.arrow_back_rounded),
                label: const Text('Retour au tableau de bord'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
