import 'package:integration_test/integration_test.dart';

import '../test/features/carte_grise/carte_grise_review_test.dart' as review;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  review.main();
}
