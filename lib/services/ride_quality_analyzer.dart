import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import '../models/ride_event.dart';
import '../models/ride_session.dart';

enum RoadSegmentGrade {
  smooth,
  moderate,
  rough,
}

class RoadQualitySegment {
  const RoadQualitySegment({
    required this.points,
    required this.grade,
  });

  final List<LatLng> points;
  final RoadSegmentGrade grade;
}

class OverallRideQuality {
  const OverallRideQuality({
    required this.rideCount,
    required this.totalDistanceMeters,
    required this.manualPotholeCount,
    required this.autoBumpCount,
    required this.avgSeverityG,
    required this.eventsPerKm,
    required this.score,
    required this.ratingLabel,
  });

  final int rideCount;
  final double totalDistanceMeters;
  final int manualPotholeCount;
  final int autoBumpCount;
  final double avgSeverityG;
  final double eventsPerKm;
  final int score; // 0 (worst) .. 100 (smoothest)
  final String ratingLabel;

  int get totalEvents => manualPotholeCount + autoBumpCount;
}

/// Computes aggregate road-quality metrics across all recorded ride sessions
/// and segments GPS polylines by local roughness/pothole density.
class RideQualityAnalyzer {
  static const double _earthRadiusMeters = 6371000.0;

  /// Calculates an overall 0–100 ride quality score from all sessions & events.
  static OverallRideQuality analyzeOverall({
    required List<RideSession> sessions,
    required List<RideEvent> events,
  }) {
    final totalDistM = sessions.fold<double>(
      0.0,
      (sum, s) => sum + s.distanceMeters,
    );

    var manualPotholes = 0;
    var autoBumps = 0;
    var severitySum = 0.0;
    var severityCount = 0;

    for (final e in events) {
      if (e.eventType == RideEvent.typePotholeManual) {
        manualPotholes++;
      } else {
        autoBumps++;
      }
      if (e.severity != null && e.severity! > 0) {
        severitySum += e.severity!;
        severityCount++;
      }
    }

    final totalEvents = manualPotholes + autoBumps;
    final avgSeverity = severityCount > 0 ? severitySum / severityCount : 0.0;
    final effectiveKm = math.max(0.25, totalDistM / 1000.0);
    final eventsPerKm =
        totalDistM > 0 ? totalEvents / (totalDistM / 1000.0) : 0.0;

    // Weighted roughness penalty: manual potholes weigh 2.2x, auto bumps 1.0x,
    // scaled by severity so smooth stretches score 85–100 and pothole-heavy
    // stretches score lower cleanly.
    final weightedPerKm =
        (manualPotholes * 2.2 + autoBumps * 1.0) / effectiveKm;
    final severityMultiplier =
        avgSeverity > 0 ? (0.7 + (avgSeverity / 3.0)).clamp(0.8, 1.8) : 1.0;
    final rawScore = sessions.isEmpty
        ? 100.0
        : (100.0 - weightedPerKm * 4.5 * severityMultiplier);
    final score = rawScore.round().clamp(0, 100);

    final ratingLabel = switch (score) {
      >= 88 => 'Smooth',
      >= 72 => 'Good',
      >= 54 => 'Fair',
      >= 35 => 'Rough',
      _ => 'Poor',
    };

    return OverallRideQuality(
      rideCount: sessions.length,
      totalDistanceMeters: totalDistM,
      manualPotholeCount: manualPotholes,
      autoBumpCount: autoBumps,
      avgSeverityG: avgSeverity,
      eventsPerKm: eventsPerKm,
      score: score,
      ratingLabel: ratingLabel,
    );
  }

  /// Splits a route polyline into contiguous quality-graded segments based on
  /// proximity (~35m) to manual potholes (rough) and auto bumps (moderate/rough).
  static List<RoadQualitySegment> gradeRouteSegments({
    required List<LatLng> routePoints,
    required List<RideEvent> events,
    double influenceRadiusMeters = 35.0,
  }) {
    if (routePoints.length < 2) return const [];

    final geoEvents = events
        .where((e) => e.latitude != null && e.longitude != null)
        .toList();

    if (geoEvents.isEmpty) {
      return [
        RoadQualitySegment(
          points: routePoints,
          grade: RoadSegmentGrade.smooth,
        ),
      ];
    }

    final segments = <RoadQualitySegment>[];
    RoadSegmentGrade? currentGrade;
    var currentPoints = <LatLng>[];

    for (var i = 0; i < routePoints.length - 1; i++) {
      final p1 = routePoints[i];
      final p2 = routePoints[i + 1];
      final midLat = (p1.latitude + p2.latitude) / 2.0;
      final midLng = (p1.longitude + p2.longitude) / 2.0;

      var grade = RoadSegmentGrade.smooth;
      for (final e in geoEvents) {
        final d = _distanceMeters(midLat, midLng, e.latitude!, e.longitude!);
        if (d <= influenceRadiusMeters) {
          if (e.eventType == RideEvent.typePotholeManual ||
              (e.severity ?? 0) >= 2.4) {
            grade = RoadSegmentGrade.rough;
            break;
          } else {
            grade = RoadSegmentGrade.moderate;
          }
        }
      }

      if (currentGrade == null) {
        currentGrade = grade;
        currentPoints = [p1, p2];
      } else if (currentGrade == grade) {
        currentPoints.add(p2);
      } else {
        segments.add(
          RoadQualitySegment(points: currentPoints, grade: currentGrade),
        );
        currentGrade = grade;
        currentPoints = [p1, p2];
      }
    }

    if (currentGrade != null && currentPoints.length >= 2) {
      segments.add(
        RoadQualitySegment(points: currentPoints, grade: currentGrade),
      );
    }

    return segments;
  }

  static double _distanceMeters(
    double lat1,
    double lng1,
    double lat2,
    double lng2,
  ) {
    final dLat = (lat2 - lat1) * math.pi / 180.0;
    final dLng = (lng2 - lng1) * math.pi / 180.0;
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1 * math.pi / 180.0) *
            math.cos(lat2 * math.pi / 180.0) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    final c = 2 * math.atan2(math.sqrt(a), math.sqrt(math.max(0.0, 1 - a)));
    return _earthRadiusMeters * c;
  }
}
