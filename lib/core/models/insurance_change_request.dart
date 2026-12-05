import 'model_utils.dart';

class InsuranceChangeRequest {
  const InsuranceChangeRequest({
    required this.id,
    required this.userId,
    required this.userEmail,
    required this.userFullName,
    required this.oldInsuranceNumber,
    required this.requestedInsuranceNumber,
    required this.status,
    required this.reason,
    required this.createdAt,
    this.reviewedAt,
    this.reviewedBy,
    this.adminComment,
  });

  final String id;
  final String userId;
  final String userEmail;
  final String userFullName;
  final String oldInsuranceNumber;
  final String requestedInsuranceNumber;

  /// "pending" | "approved" | "rejected"
  final String status;

  final String reason;
  final DateTime createdAt;
  final DateTime? reviewedAt;
  final String? reviewedBy;
  final String? adminComment;

  bool get isPending => status == 'pending';
  bool get isApproved => status == 'approved';
  bool get isRejected => status == 'rejected';

  factory InsuranceChangeRequest.fromJson(Map<String, dynamic> json) {
    return InsuranceChangeRequest(
      id: json['id'] as String? ?? '',
      userId: json['userId'] as String? ?? '',
      userEmail: json['userEmail'] as String? ?? '',
      userFullName: json['userFullName'] as String? ?? '',
      oldInsuranceNumber: json['oldInsuranceNumber'] as String? ?? '',
      requestedInsuranceNumber:
          json['requestedInsuranceNumber'] as String? ?? '',
      status: json['status'] as String? ?? 'pending',
      reason: json['reason'] as String? ?? '',
      createdAt: dateTimeFromJson(json['createdAt']) ?? DateTime.now(),
      reviewedAt: dateTimeFromJson(json['reviewedAt']),
      reviewedBy: json['reviewedBy'] as String?,
      adminComment: json['adminComment'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'userId': userId,
      'userEmail': userEmail,
      'userFullName': userFullName,
      'oldInsuranceNumber': oldInsuranceNumber,
      'requestedInsuranceNumber': requestedInsuranceNumber,
      'status': status,
      'reason': reason,
      'createdAt': createdAt.toIso8601String(),
      'reviewedAt': reviewedAt?.toIso8601String(),
      'reviewedBy': reviewedBy,
      'adminComment': adminComment,
    };
  }
}
