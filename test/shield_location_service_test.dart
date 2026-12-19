import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:raksha/services/shield_location_service.dart';

void main() {
  test('polls coordinates immediately and repeatedly until stopped', () async {
    var fetches = 0;
    final positions = <Position>[];
    final errors = <Object>[];
    final service = ShieldLocationService(
      isLocationEnabled: () async => true,
      checkPermission: () async => LocationPermission.always,
      fetchPosition: () async => _position(++fetches),
      interval: const Duration(milliseconds: 10),
      requiresAlwaysPermission: false,
    );

    await service.start(
      onPosition: positions.add,
      onError: (error, _) => errors.add(error),
    );
    await Future<void>.delayed(const Duration(milliseconds: 35));
    await service.stop();
    final stoppedFetchCount = fetches;

    await Future<void>.delayed(const Duration(milliseconds: 25));
    expect(fetches, greaterThanOrEqualTo(2));
    expect(positions.length, fetches);
    expect(service.isTracking, isFalse);
    expect(service.latestPosition, isNull);
    expect(errors, isEmpty);
    expect(fetches, stoppedFetchCount);
  });

  test('does not start when location services are off', () async {
    final service = ShieldLocationService(
      isLocationEnabled: () async => false,
      checkPermission: () async => LocationPermission.always,
      fetchPosition: () async => _position(1),
      requiresAlwaysPermission: false,
    );

    await expectLater(
      service.start(onPosition: (_) {}, onError: (_, __) {}),
      throwsA(isA<StateError>()),
    );
    expect(service.isTracking, isFalse);
  });

  test('requires Always permission for iOS background tracking', () async {
    var askedForPermission = false;
    final service = ShieldLocationService(
      isLocationEnabled: () async => true,
      checkPermission: () async => LocationPermission.denied,
      requestPermission: () async {
        askedForPermission = true;
        return LocationPermission.whileInUse;
      },
      fetchPosition: () async => _position(1),
      requiresAlwaysPermission: true,
    );

    await expectLater(
      service.start(onPosition: (_) {}, onError: (_, __) {}),
      throwsA(isA<StateError>()),
    );
    expect(askedForPermission, isTrue);
    expect(service.isTracking, isFalse);
  });
}

Position _position(int sequence) => Position(
      longitude: 77.0 + sequence,
      latitude: 28.0 + sequence,
      timestamp: DateTime.now(),
      accuracy: 5,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
      floor: null,
      isMocked: false,
    );
