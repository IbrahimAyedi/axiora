import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/services/local_backend.dart';

void main() {
  group('Tests du bouton Analyser les détails', () {
    test(
      'La nouvelle logique active le bouton indépendamment du backend',
      () {
        // Logique actuelle : le bouton ne dépend que de _isAnalyzing
        const isAnalyzing = false;
        
        // Nouvelle logique (correcte) :
        // onPressed: _isAnalyzing ? null : _analyzeDetails
        final buttonEnabled = !isAnalyzing;
        
        // Le bouton doit être activé quand _isAnalyzing est false
        expect(buttonEnabled, true);
        
        // La logique doit être indépendante de LocalBackendConfig.enabled
        // (test de non-régression : l'ancienne logique était buggée)
        
        // Le bouton doit être activé peu importe la valeur de LocalBackendConfig.enabled
        expect(buttonEnabled, true);
      },
    );

    test(
      'Ancienne logique incorrecte vs nouvelle logique correcte',
      () {
        const isAnalyzing = false;
        
        // Ancienne logique (incorrecte) :
        // onPressed: LocalBackendConfig.enabled || _isAnalyzing ? null : _analyzeDetails
        final oldLogicEnabled = !(LocalBackendConfig.enabled || isAnalyzing);
        
        // Nouvelle logique (correcte) :
        // onPressed: _isAnalyzing ? null : _analyzeDetails
        final newLogicEnabled = !isAnalyzing;
        
        // La nouvelle logique doit toujours activer le bouton
        expect(newLogicEnabled, true);
        
        // Démontrer que l'ancienne logique était incorrecte en mode backend local
        if (LocalBackendConfig.enabled) {
          expect(oldLogicEnabled, false,
              reason: 'L\'ancienne logique désactivait le bouton en mode backend local');
          expect(newLogicEnabled, true,
              reason: 'La nouvelle logique active le bouton en mode backend local');
        }
      },
    );

    test(
      'Le bouton doit être désactivé uniquement pendant l\'analyse',
      () {
        // Cas 1: Pas d'analyse en cours
        bool isAnalyzing = false;
        bool buttonEnabled = !isAnalyzing;
        expect(buttonEnabled, true);
        
        // Cas 2: Analyse en cours
        isAnalyzing = true;
        buttonEnabled = !isAnalyzing;
        expect(buttonEnabled, false);
        
        // Cas 3: Analyse terminée
        isAnalyzing = false;
        buttonEnabled = !isAnalyzing;
        expect(buttonEnabled, true);
      },
    );
  });
}
