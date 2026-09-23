import 'package:flutter_test/flutter_test.dart';
import 'package:school_service_mobile/src/shared/live_location_snapshot_order.dart';

void main() {
  group('shouldAcceptLiveLocationSnapshot', () {
    final accepted = DateTime.utc(2026, 9, 22, 12);

    test('accepts the first snapshot', () {
      expect(
        shouldAcceptLiveLocationSnapshot(
          incomingTimestamp: null,
          lastAcceptedTimestamp: null,
        ),
        isTrue,
      );
    });

    test('accepts an equal or newer timestamp', () {
      expect(
        shouldAcceptLiveLocationSnapshot(
          incomingTimestamp: accepted,
          lastAcceptedTimestamp: accepted,
        ),
        isTrue,
      );
      expect(
        shouldAcceptLiveLocationSnapshot(
          incomingTimestamp: accepted.add(const Duration(seconds: 1)),
          lastAcceptedTimestamp: accepted,
        ),
        isTrue,
      );
    });

    test('rejects an older or missing timestamp after acceptance', () {
      expect(
        shouldAcceptLiveLocationSnapshot(
          incomingTimestamp: accepted.subtract(const Duration(seconds: 1)),
          lastAcceptedTimestamp: accepted,
        ),
        isFalse,
      );
      expect(
        shouldAcceptLiveLocationSnapshot(
          incomingTimestamp: null,
          lastAcceptedTimestamp: accepted,
        ),
        isFalse,
      );
    });
  });
}
