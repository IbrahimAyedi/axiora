import 'dart:ui';

import '../../../../core/models/official_constat_form.dart';
import 'reconstruction_scene.dart';

/// Outlines shared by the editor, preview and official croquis.
class ReconstructionShape {
  ReconstructionShape(String vertices, {this.fill, this.stroke})
    : points = [
        for (final pair in vertices.split(' '))
          Offset(
            double.parse(pair.split(',').first) / 100 - .5,
            double.parse(pair.split(',').last) / 100 - .5,
          ),
      ];

  final List<Offset> points;
  final Color? fill;
  final Color? stroke;
}

const _white = Color(0xFFF8FBFF);
const _dark = Color(0xFF263950);
const _red = Color(0xFFB91C1C);
const _blue = Color(0xFF1763CA);
const _orange = Color(0xFFCD640E);
const _road = Color(0xFFC5CFDB);

final _shapes = <ReconstructionKind, List<ReconstructionShape>>{
  ReconstructionKind.vehicleA: _car(_blue, 'A'),
  ReconstructionKind.vehicleB: _car(_orange, 'B'),
  ReconstructionKind.road: [
    ReconstructionShape('0,0 100,0 100,100 0,100 0,0', fill: _road),
  ],
  ReconstructionKind.intersection: [
    ReconstructionShape(
      '32,0 68,0 68,32 100,32 100,68 68,68 68,100 32,100 32,68 0,68 0,32 32,32 32,0',
      fill: _road,
    ),
  ],
  ReconstructionKind.solidLine: [ReconstructionShape('0,50 100,50')],
  ReconstructionKind.dashedLine: [
    for (var x = 0; x < 100; x += 20) ReconstructionShape('$x,50 ${x + 12},50'),
  ],
  ReconstructionKind.laneDivider: [
    ReconstructionShape('0,25 100,25'),
    ReconstructionShape('0,75 100,75'),
  ],
  ReconstructionKind.crosswalk: [
    for (var x = 0; x < 100; x += 20)
      ReconstructionShape(
        '$x,0 ${x + 9},0 ${x + 9},100 $x,100 $x,0',
        fill: _white,
      ),
  ],
  ReconstructionKind.stop: [
    ReconstructionShape(
      '28,3 72,3 97,28 97,72 72,97 28,97 3,72 3,28 28,3',
      fill: _red,
    ),
    ..._lettering(
      'STOP',
      left: 9,
      top: 37,
      width: 82,
      height: 26,
      color: _white,
    ),
  ],
  ReconstructionKind.yieldSign: [
    ReconstructionShape('2,4 98,4 50,96 2,4', fill: _red),
    ReconstructionShape('18,16 82,16 50,78 18,16', fill: _white),
  ],
  ReconstructionKind.trafficLight: [
    ReconstructionShape(
      '0,20 8,2 92,2 100,20 100,80 92,98 8,98 0,80 0,20',
      fill: _dark,
    ),
    _lamp(20, const Color(0xFFEF6560)),
    _lamp(50, const Color(0xFFFFCE5A)),
    _lamp(80, const Color(0xFF70D281)),
  ],
  ReconstructionKind.obstacle: [
    ReconstructionShape(
      '8,8 92,8 92,92 8,92 8,8',
      fill: const Color(0xFFFFD79B),
    ),
    ReconstructionShape('8,33 33,8'),
    ReconstructionShape('8,67 67,8'),
    ReconstructionShape('17,92 92,17'),
    ReconstructionShape('51,92 92,51'),
  ],
  ReconstructionKind.arrow: [
    ReconstructionShape(
      '2,39 64,39 64,12 98,50 64,88 64,61 2,61 2,39',
      fill: const Color(0xFF007C83),
    ),
  ],
  ReconstructionKind.collision: [
    ReconstructionShape(
      '50,4 60,35 91,17 75,45 99,55 72,64 80,93 53,76 28,97 31,67 2,55 31,45 12,18 42,34 50,4',
      fill: const Color(0xFFFFD79B),
      stroke: _red,
    ),
  ],
};

ReconstructionShape _lamp(int x, Color fill) => ReconstructionShape(
  '${x - 6},23 ${x + 6},23 ${x + 10},50 ${x + 6},77 ${x - 6},77 ${x - 10},50 ${x - 6},23',
  fill: fill,
  stroke: _white,
);

List<ReconstructionShape> _car(Color color, String letter) => [
  for (final x in [18, 73])
    for (final y in [0, 87])
      ReconstructionShape(
        '$x,$y ${x + 12},$y ${x + 12},${y + 13} $x,${y + 13} $x,$y',
        fill: _dark,
      ),
  ReconstructionShape(
    '0,23 9,11 69,9 91,15 100,28 100,72 91,85 69,91 9,89 0,77 0,23',
    fill: color,
  ),
  ReconstructionShape(
    '18,24 65,23 78,34 78,66 65,77 18,76 13,63 13,37 18,24',
    fill: _dark,
  ),
  ReconstructionShape('28,29 57,29 57,71 28,71 28,29', fill: color),
  ReconstructionShape('65,27 75,36 75,64 65,73', stroke: _white),
  ReconstructionShape('89,23 96,30', stroke: _white),
  ReconstructionShape('89,77 96,70', stroke: _white),
  ReconstructionShape('5,25 5,35', stroke: const Color(0xFFFFA7A4)),
  ReconstructionShape('5,65 5,75', stroke: const Color(0xFFFFA7A4)),
  ..._lettering(
    letter,
    left: 35,
    top: 34,
    width: 16,
    height: 32,
    color: _white,
  ),
];

List<ReconstructionShape> reconstructionShapes(ReconstructionElement element) =>
    _shapes[element.kind] ??
    [
      ReconstructionShape('0,0 100,0 100,100 0,100 0,0', fill: _white),
      ..._lettering(element.text, left: 4, top: 24, width: 92, height: 52),
    ];

final reconstructionInitialImpactShapes = [
  ReconstructionShape(
    '50,2 69,8 85,21 96,40 96,60 85,79 69,92 50,98 31,92 15,79 4,60 4,40 15,21 31,8 50,2',
    fill: _white,
    stroke: _red,
  ),
  ReconstructionShape('27,50 73,50', stroke: _red),
  ReconstructionShape('50,27 50,73', stroke: _red),
];

Offset impactScenePoint(ReconstructionElement vehicle, Offset impact) =>
    vehicle.scenePoint(Offset(impact.dx, impact.dy * .8));

bool isOnVehicleBody(Offset local) =>
    local.dy.abs() <= .4 &&
    local.dx.abs() <= .5 &&
    (local.dx.abs() <= .41 || local.dy.abs() <= .28);

Offset vehicleImpactPoint(Offset vehicleLocal) =>
    Offset(vehicleLocal.dx, vehicleLocal.dy / .8);

FormPoint officialImpactPoint(Offset impact) =>
    FormPoint(x: .5 + .76 * impact.dx, y: .5 + .64 * impact.dy);

const reconstructionImpactSize = .055;
const maxOfficialSketchPoints = 2000;

List<FormPoint> officialSketch(ReconstructionScene scene) {
  final result = <FormPoint>[];
  void append(
    List<ReconstructionShape> shapes,
    Offset Function(Offset) transform,
  ) {
    for (final shape in shapes) {
      for (final (index, local) in shape.points.indexed) {
        final position = transform(local);
        result.add(
          FormPoint(
            x: position.dx.clamp(0, 1),
            y: position.dy.clamp(0, 1),
            startsStroke: index == 0,
          ),
        );
      }
    }
  }

  for (final element in scene.paintOrder) {
    append(reconstructionShapes(element), element.scenePoint);
  }
  final vehicle = scene.vehicle(ReconstructionKind.vehicleA);
  final impact = scene.impactA;
  if (vehicle != null && impact != null) {
    final center = impactScenePoint(vehicle, impact);
    append(
      reconstructionInitialImpactShapes,
      (point) => center + point * reconstructionImpactSize,
    );
  }
  return result;
}

// A compact line alphabet keeps text legible in the server's stroke-only format.
const _glyphs = <String, String>{
  'A': '06 03 21 43 46/04 44',
  'B': '06 01 31 42 33 03/33 44 45 36 06',
  'C': '41 11 02 05 16 46',
  'D': '06 01 21 42 45 26 06',
  'E': '41 01 06 46/03 33',
  'F': '06 01 41/03 33',
  'G': '41 11 02 05 16 46 44 24',
  'H': '01 06/41 46/03 43',
  'I': '01 41/21 26/06 46',
  'J': '01 41 45 36 16 05',
  'K': '01 06/41 03 46',
  'L': '01 06 46',
  'M': '06 01 23 41 46',
  'N': '06 01 46 41',
  'O': '11 31 42 45 36 16 05 02 11',
  'P': '06 01 31 42 43 34 04',
  'Q': '11 31 42 45 36 16 05 02 11/24 46',
  'R': '06 01 31 42 43 34 04/24 46',
  'S': '41 11 02 13 33 44 45 36 06',
  'T': '01 41/21 26',
  'U': '01 05 16 36 45 41',
  'V': '01 26 41',
  'W': '01 16 24 36 41',
  'X': '01 46/41 06',
  'Y': '01 23 41/23 26',
  'Z': '01 41 06 46',
  '0': '11 31 42 45 36 16 05 02 11/05 42',
  '1': '02 21 26/06 46',
  '2': '02 11 31 42 43 06 46',
  '3': '01 41 23 43 45 36 06',
  '4': '31 04 44/31 36',
  '5': '41 01 03 33 44 45 36 06',
  '6': '31 11 02 05 16 36 45 44 33 03',
  '7': '01 41 16',
  '8': '11 31 42 33 13 02 11/13 04 05 16 36 45 44 33',
  '9': '44 14 03 02 11 31 42 45 36 16',
  '-': '03 43',
  '.': '26 36',
  ',': '36 27',
  '/': '06 41',
  "'": '21 12',
  '!': '21 24/26 36',
  '?': '02 11 31 42 23 24/26 36',
  ':': '22 32/25 35',
};
const _accents = <String, (String, String)>{
  'À': ('A', '10 21'),
  'Â': ('A', '11 20 31'),
  'Ä': ('A', '10 11/30 31'),
  'Ç': ('C', '26 37 17'),
  'È': ('E', '10 21'),
  'É': ('E', '21 30'),
  'Ê': ('E', '11 20 31'),
  'Ë': ('E', '10 11/30 31'),
  'Î': ('I', '11 20 31'),
  'Ï': ('I', '10 11/30 31'),
  'Ô': ('O', '11 20 31'),
  'Ù': ('U', '10 21'),
  'Û': ('U', '11 20 31'),
  'Ü': ('U', '10 11/30 31'),
};

String? reconstructionAnnotationError(String input) {
  if (input.trim().isEmpty || input.trim().length > 24) {
    return 'Saisissez entre 1 et 24 caractères.';
  }
  final text = input.toUpperCase().replaceAll('’', "'");
  if (text
      .split('')
      .any(
        (c) => c != ' ' && !_glyphs.containsKey(c) && !_accents.containsKey(c),
      )) {
    return 'Utilisez des lettres latines, des chiffres ou . , - / ! ? :';
  }
  return null;
}

List<ReconstructionShape> _lettering(
  String value, {
  required double left,
  required double top,
  required double width,
  required double height,
  Color? color,
}) {
  if (value.isEmpty) return [];
  final text = value.toUpperCase().replaceAll('’', "'");
  final advance = width / text.length;
  return [
    for (final (index, char) in text.split('').indexed)
      if (char != ' ')
        for (final stroke in _glyphStrokes(char))
          ReconstructionShape(
            stroke
                .split(' ')
                .map((point) {
                  final x =
                      left +
                      index * advance +
                      int.parse(point[0]) * advance / 5;
                  final y = top + int.parse(point[1]) * height / 7;
                  return '$x,$y';
                })
                .join(' '),
            stroke: color,
          ),
  ];
}

List<String> _glyphStrokes(String char) {
  final accent = _accents[char];
  final glyph = _glyphs[accent?.$1 ?? char] ?? _glyphs['?']!;
  return [...glyph.split('/'), if (accent != null) ...accent.$2.split('/')];
}
