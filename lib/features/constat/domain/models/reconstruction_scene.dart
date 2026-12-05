import 'dart:math' as math;
import 'dart:ui';

enum ReconstructionKind {
  vehicleA('Véhicule A', .22, .115),
  vehicleB('Véhicule B', .22, .115),
  road('Route droite', .90, .32, layer: 0),
  intersection('Intersection', .90, .90, layer: 0),
  solidLine('Ligne continue', .52, .025, layer: 1),
  dashedLine('Ligne discontinue', .52, .025, layer: 1),
  laneDivider('Séparation de voies', .52, .045, layer: 1),
  crosswalk('Passage piéton', .24, .25, layer: 1),
  stop('STOP', .14, .14),
  yieldSign('Cédez le passage', .14, .13),
  trafficLight('Feu de circulation', .13, .065),
  obstacle('Obstacle', .14, .12),
  arrow('Trajectoire', .23, .10, layer: 3),
  collision('Collision secondaire', .10, .10, layer: 3),
  annotation('Annotation', .39, .07, layer: 3);

  const ReconstructionKind(
    this.label,
    this.width,
    this.height, {
    this.layer = 2,
  });

  final String label;
  final double width;
  final double height;
  final int layer;

  bool get isVehicle => this == vehicleA || this == vehicleB;

  Size sizeFor(String text) => this == annotation
      ? Size(.04 + .024 * text.length, height)
      : Size(width, height);
}

class ReconstructionElement {
  const ReconstructionElement({
    required this.id,
    required this.kind,
    required this.center,
    this.angle = 0,
    this.scale = 1,
    this.text = '',
  });

  final int id;
  final ReconstructionKind kind;
  final Offset center;
  final double angle;
  final double scale;
  final String text;

  Size get size => kind.sizeFor(text) * scale;

  Offset scenePoint(Offset local) {
    final x = local.dx * size.width;
    final y = local.dy * size.height;
    return center +
        Offset(
          x * math.cos(angle) - y * math.sin(angle),
          x * math.sin(angle) + y * math.cos(angle),
        );
  }

  Offset localPoint(Offset point) {
    final delta = point - center;
    return Offset(
      (delta.dx * math.cos(angle) + delta.dy * math.sin(angle)) / size.width,
      (-delta.dx * math.sin(angle) + delta.dy * math.cos(angle)) / size.height,
    );
  }

  bool contains(Offset point) {
    final local = localPoint(point);
    if (kind == ReconstructionKind.intersection) {
      return local.dx.abs() <= .5 &&
          local.dy.abs() <= .5 &&
          (local.dx.abs() <= .18 || local.dy.abs() <= .18);
    }
    return local.dx.abs() <= .5 && local.dy.abs() <= .5;
  }

  ReconstructionElement copyWith({
    Offset? center,
    double? angle,
    double? scale,
    String? text,
  }) {
    final nextAngle = (angle ?? this.angle) % (2 * math.pi);
    final nextText = text ?? this.text;
    final dimensions = kind.sizeFor(nextText);
    final cosine = math.cos(nextAngle).abs();
    final sine = math.sin(nextAngle).abs();
    final rotatedWidth = dimensions.width * cosine + dimensions.height * sine;
    final rotatedHeight = dimensions.width * sine + dimensions.height * cosine;
    final maxScale = math.min(2.0, 1 / math.max(rotatedWidth, rotatedHeight));
    final nextScale = (scale ?? this.scale).clamp(.5, maxScale);
    final marginX = (rotatedWidth * nextScale / 2).clamp(0.0, .5);
    final marginY = (rotatedHeight * nextScale / 2).clamp(0.0, .5);
    final nextCenter = center ?? this.center;
    return ReconstructionElement(
      id: id,
      kind: kind,
      center: Offset(
        nextCenter.dx.clamp(marginX, 1 - marginX),
        nextCenter.dy.clamp(marginY, 1 - marginY),
      ),
      angle: nextAngle,
      scale: nextScale,
      text: nextText,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': kind.name,
    'x': center.dx,
    'y': center.dy,
    'angle': angle,
    'scale': scale,
    if (text.isNotEmpty) 'text': text,
  };

  factory ReconstructionElement.fromJson(Map<String, dynamic> json) =>
      ReconstructionElement(
        id: json['id'] as int,
        kind: ReconstructionKind.values.byName(json['type'] as String),
        center: Offset(_bounded(json['x'], 0, 1), _bounded(json['y'], 0, 1)),
        angle: _bounded(json['angle'], 0, 2 * math.pi),
        scale: _bounded(json['scale'], .5, 2),
        text: json['text'] as String? ?? '',
      );
}

enum ReconstructionTemplate {
  rear('Collision arrière'),
  side('Collision latérale'),
  junction('Accident dans une intersection'),
  laneChange('Changement de voie'),
  blank('Scène vierge');

  const ReconstructionTemplate(this.label);
  final String label;
}

class ReconstructionScene {
  ReconstructionScene({
    Iterable<ReconstructionElement> elements = const [],
    this.impactA,
    this.validated = false,
  }) : elements = List.unmodifiable(elements);

  static const maxElements = 24;
  final List<ReconstructionElement> elements;

  /// Coordinates relative to A's body, with the front facing right.
  final Offset? impactA;
  final bool validated;

  ReconstructionElement? vehicle(ReconstructionKind kind) {
    for (final element in elements) {
      if (element.kind == kind) return element;
    }
    return null;
  }

  List<ReconstructionElement> get paintOrder => [
    for (var layer = 0; layer <= 3; layer++)
      ...elements.where((element) => element.kind.layer == layer),
  ];

  String? validationError({required bool withThirdParty}) {
    if (vehicle(ReconstructionKind.vehicleA) == null) {
      return 'Ajoutez le véhicule A.';
    }
    final hasB = vehicle(ReconstructionKind.vehicleB) != null;
    if (withThirdParty && !hasB) return 'Ajoutez le véhicule B.';
    if (!withThirdParty && hasB) {
      return 'Retirez le véhicule B ou renseignez son assurance à l’étape 5.';
    }
    if (impactA == null) return 'Placez le choc initial sur le véhicule A.';
    return null;
  }

  Map<String, dynamic> toJson() => {
    'version': 1,
    'elements': elements.map((item) => item.toJson()).toList(),
    if (impactA case final point?) 'impactA': {'x': point.dx, 'y': point.dy},
    'validated': validated,
  };

  static ReconstructionScene? tryFromJson(Object? raw) {
    if (raw is! Map || raw['version'] != 1) return null;
    try {
      final elements = (raw['elements'] as List)
          .map(
            (item) => ReconstructionElement.fromJson(
              Map<String, dynamic>.from(item as Map),
            ),
          )
          .toList();
      if (elements.length > maxElements ||
          elements.map((element) => element.id).toSet().length !=
              elements.length ||
          ReconstructionKind.values
              .where((kind) => kind.isVehicle)
              .any(
                (kind) =>
                    elements.where((element) => element.kind == kind).length >
                    1,
              )) {
        return null;
      }
      final impact = raw['impactA'] as Map?;
      return ReconstructionScene(
        elements: elements,
        impactA: impact == null
            ? null
            : Offset(
                _bounded(impact['x'], -.5, .5),
                _bounded(impact['y'], -.5, .5),
              ),
        validated: raw['validated'] == true,
      );
    } on TypeError {
      return null;
    } on ArgumentError {
      return null;
    } on FormatException {
      return null;
    }
  }

  factory ReconstructionScene.template(
    ReconstructionTemplate template, {
    required bool withThirdParty,
  }) {
    if (template == ReconstructionTemplate.blank) return ReconstructionScene();
    final elements = <ReconstructionElement>[];
    void add(ReconstructionKind kind, double x, double y, [double angle = 0]) {
      elements.add(
        ReconstructionElement(
          id: elements.length + 1,
          kind: kind,
          center: Offset(x, y),
          angle: angle,
        ).copyWith(),
      );
    }

    add(
      template == ReconstructionTemplate.junction
          ? ReconstructionKind.intersection
          : ReconstructionKind.road,
      .5,
      .5,
    );
    switch (template) {
      case ReconstructionTemplate.rear:
        add(ReconstructionKind.vehicleA, .39, .58);
        if (withThirdParty) add(ReconstructionKind.vehicleB, .63, .58);
      case ReconstructionTemplate.side:
        add(ReconstructionKind.vehicleA, .36, .56);
        if (withThirdParty) {
          add(ReconstructionKind.vehicleB, .58, .51, math.pi / 2);
        }
      case ReconstructionTemplate.junction:
        add(ReconstructionKind.vehicleA, .34, .57);
        if (withThirdParty) {
          add(ReconstructionKind.vehicleB, .54, .35, math.pi / 2);
        }
      case ReconstructionTemplate.laneChange:
        add(ReconstructionKind.dashedLine, .5, .5);
        add(ReconstructionKind.vehicleA, .36, .56, -.25);
        if (withThirdParty) add(ReconstructionKind.vehicleB, .58, .42);
      case ReconstructionTemplate.blank:
        break;
    }
    return ReconstructionScene(elements: elements);
  }
}

double _bounded(Object? value, double min, double max) {
  if (value is! num || !value.isFinite || value < min || value > max) {
    throw const FormatException('Coordonnée de reconstitution invalide');
  }
  return value.toDouble();
}
