import 'package:flutter/material.dart';

enum AutomotiveArtworkKind {
  dashboard('assets/images/axiora-automotive.webp'),
  auth('assets/images/axiora-auth-automotive.webp');

  const AutomotiveArtworkKind(this.asset);
  final String asset;
}

class AutomotiveArtwork extends StatelessWidget {
  const AutomotiveArtwork({
    this.alignment = Alignment.bottomCenter,
    this.kind = AutomotiveArtworkKind.dashboard,
    super.key,
  });

  final AlignmentGeometry alignment;
  final AutomotiveArtworkKind kind;

  @override
  Widget build(BuildContext context) => Image.asset(
    kind.asset,
    fit: BoxFit.cover,
    alignment: alignment,
    excludeFromSemantics: true,
  );
}
