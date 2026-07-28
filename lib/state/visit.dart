import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api_client.dart';
import '../models/models.dart';
import 'auth.dart';

/// REST calls for the dealer check-in / check-out flow.
class VisitsRepo {
  VisitsRepo(this._dio);
  final Dio _dio;

  /// The caller's current active visit, or null if not checked in.
  Future<DealerVisit?> active() => guard(() async {
        final res = await _dio.get<Map<String, dynamic>>('/visits/active');
        final a = res.data?['active'];
        return a == null ? null : DealerVisit.fromJson(a as Map<String, dynamic>);
      });

  Future<DealerVisit> checkIn({
    required int dealerId,
    required double latitude,
    required double longitude,
    double? accuracyM,
  }) =>
      guard(() async {
        final res = await _dio.post<Map<String, dynamic>>('/visits/check-in', data: {
          'dealer_id': dealerId,
          'latitude': latitude,
          'longitude': longitude,
          'location_accuracy_m': ?accuracyM,
        });
        return DealerVisit.fromJson(res.data!);
      });

  Future<DealerVisit> checkOut({
    required double latitude,
    required double longitude,
    double? accuracyM,
  }) =>
      guard(() async {
        final res = await _dio.post<Map<String, dynamic>>('/visits/check-out', data: {
          'latitude': latitude,
          'longitude': longitude,
          'location_accuracy_m': ?accuracyM,
        });
        return DealerVisit.fromJson(res.data!);
      });
}

final visitsRepoProvider = Provider((ref) => VisitsRepo(ref.watch(apiClientProvider)));

/// Session state for the current dealer visit. `initializing` is true while the
/// active visit is being restored on login, so the router can hold on a splash
/// rather than flashing the check-in screen.
class VisitState {
  final bool initializing;
  final DealerVisit? active;

  const VisitState({this.initializing = false, this.active});

  bool get isCheckedIn => active != null && active!.isActive;

  VisitState copyWith({bool? initializing, DealerVisit? active, bool clearActive = false}) =>
      VisitState(
        initializing: initializing ?? this.initializing,
        active: clearActive ? null : (active ?? this.active),
      );
}

/// Holds the salesperson's active dealer visit. Fetches it when a salesperson
/// signs in; check-in / check-out mutate it and, through the router's refresh,
/// move the app between the check-in home and the dealer session.
final visitProvider = NotifierProvider<VisitNotifier, VisitState>(VisitNotifier.new);

class VisitNotifier extends Notifier<VisitState> {
  VisitsRepo get _repo => ref.read(visitsRepoProvider);

  @override
  VisitState build() {
    // Re-fetch whenever the signed-in user changes (login, logout, switch).
    ref.listen(authProvider.select((s) => s.user?.userId), (_, _) => _restore());
    _restore();
    return const VisitState(initializing: true);
  }

  Future<void> _restore() async {
    final user = ref.read(authProvider).user;
    // Only salespeople have visits; everyone else is never "checked in".
    if (user == null || !user.isSalesperson) {
      state = const VisitState();
      return;
    }
    state = const VisitState(initializing: true);
    try {
      state = VisitState(active: await _repo.active());
    } catch (_) {
      state = const VisitState();
    }
  }

  Future<void> checkIn({
    required int dealerId,
    required double latitude,
    required double longitude,
    double? accuracyM,
  }) async {
    final v = await _repo.checkIn(
      dealerId: dealerId, latitude: latitude, longitude: longitude, accuracyM: accuracyM,
    );
    state = VisitState(active: v);
  }

  Future<void> checkOut({
    required double latitude,
    required double longitude,
    double? accuracyM,
  }) async {
    await _repo.checkOut(latitude: latitude, longitude: longitude, accuracyM: accuracyM);
    state = const VisitState();
  }
}
