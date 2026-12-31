/// Limits shared by JSON lists, embedded manifests, chapter trees and
/// generic column discovery. Only declared, visible records are candidates.
bool publicRecord(Map row) {
  final content = row['content'];
  final status = row['status'];
  return row['isAd'] != true &&
      row['sponsored'] != true &&
      row['hidden'] != true &&
      row['visible'] != false &&
      row['public'] != false &&
      row['private'] != true &&
      row['protected'] != true &&
      row['login_required'] != true &&
      row['requiresLogin'] != true &&
      row['isLocked'] != true &&
      row['isAccessibleForFree'] != false &&
      row['isAccessibleForFree'] != 'False' &&
      row['isAccessibleForFree'] != 'false' &&
      row['type'] != 'advertisement' &&
      !(content is Map && content['protected'] == true) &&
      !(status is String &&
          const {'private', 'draft', 'trash', 'password-protected', 'hidden'}
              .contains(status.toLowerCase()));
}
