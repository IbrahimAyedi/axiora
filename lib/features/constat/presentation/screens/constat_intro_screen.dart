import 'package:flutter/material.dart';

import '../../../../app/router/route_names.dart';
import '../widgets/constat_flow_screen.dart';

// screen d'intro mte3 constat flow
// ywarri introduction 9bal ma user yebda accident report
class ConstatIntroScreen extends StatelessWidget {
  const ConstatIntroScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const ConstatFlowScreen(
      // title mte3 screen
      title: 'Constat en ligne',

      // subtitle mte3 screen
      subtitle: 'Déclaration guidée',
      currentStep: 1,

      // icon mte3 intro
      icon: Icons.assignment_outlined,

      // description tفسر chnowa bech ya3mel user
      description:
          'Déclarez votre accident en neuf étapes. Vous pouvez reprendre un brouillon plus tard.',

      // checklist mte3 steps eli user bech yet3ada bihom
      checklist: [
        'Indiquez la date, le lieu et les circonstances de l’accident.',
        'Renseignez les conducteurs, les véhicules et les assurances.',
        'Ajoutez les photos et le croquis avant de vérifier et de signer.',
      ],

      // text mte3 primary button
      primaryLabel: 'Commencer le constat',

      // route eli yemchi leha ki user yenzel primary button
      primaryRoute: RouteNames.accidentInfoPath,

      // nawwriw back button bech user yrja3 lel home ken yji men push
      showBackButton: true,
    );
  }
}
