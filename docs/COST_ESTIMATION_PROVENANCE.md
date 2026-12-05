# HOW AXIORA COST ESTIMATION WORKS

This documents the active implementation in `damage_ai` without changing its
estimation rules or PanelPilot models.

## Pipeline and value provenance

1. **Damage input.** PanelPilot runs its damage detector and exposes AXIORA's
   six canonical findings: `dent`, `scratch`, `crack`, `glass_shatter`,
   `lamp_broken`, and `tire_flat`.
2. **Panel association.** The panel segmentation model supplies physical panel
   instances. A finding is assigned by mask/box overlap only when overlap is at
   least 0.20 and the result is not ambiguous. Otherwise it remains
   `unassigned` for review. Overlapping detections of the same damage class on
   the same panel instance are grouped geometrically before severity is
   assessed.
3. **Severity input.** `pipeline/severity.py` starts from a deterministic class
   rank (`scratch` 1; `dent`/`crack` 2; destructive glass/lamp/tire findings 3),
   then raises it for at least 30% visible-panel coverage or at least three
   distinct findings on a panel. The output is `faible`, `moyenne`, or
   `élevée`.
4. **Repair or replacement.** `estimator/panel_cost.py` replaces destructive
   findings (`lamp_broken`, `glass_shatter`, `tire_flat`) and an `élevée`
   bumper crack. Other scopes are repairs.
5. **Part source and vehicle matching.** The active estimator reads only
   `damage_ai/data/parts_prices.csv`. It does not read the collected or web
   cache CSV files for a quote. Candidate rows match part category plus
   make/model/year, with `Any` as fallback; exact make/model rows win. Vehicle
   makes pass through `estimator/vehicle.py`, including canonical
   `Mercedes-Benz` normalization and collapse of repeated OCR tokens.
6. **Labor and paint.** Each damage type gets `bas`, `moyenne`, and `haut`
   labor/paint values from `estimator/repair_rules.json`. Within one physical
   panel scope, the estimator takes the maximum applicable labor and maximum
   applicable paint for each tier; it does not add every finding. Destructive
   replacement sets paint to zero. A replacement part uses the CSV minimum for
   `bas`, the arithmetic mean of the CSV minimum and maximum for `moyenne`, and
   the CSV maximum for `haut`.
7. **Panel grouping.** Cost scopes are keyed by `panel_id`. All findings on the
   same physical panel instance share one scope, including distinct regions.
   An unassigned finding receives its own provisional scope because there is no
   safe physical-panel identity.
8. **Totals.** For every panel and tier,
   `total = labor + paint + parts`. Overall **Minimum** is the sum of panel
   `bas.total` values, **Moyenne** is the sum of panel
   `moyenne.total` values, and **Maximum** is the sum of panel `haut.total`
   values. Moyenne is explicitly supplied by these estimator options; Flutter
   does not calculate `(minimum + maximum) / 2`. The backend's separate
   `recommended_total` selects each panel's severity tier and can therefore
   differ from all three same-tier scenarios. It is retained in data for
   compatibility but is no longer displayed as a prominent standalone cost.

## Actual tested example: `response-000033.json`

This existing PanelPilot QA fixture contains two panel scopes:

| Panel | Finding / severity | Action | Parts (TND) | Labor bas / moyenne / haut | Paint bas / moyenne / haut | Panel minimum / moyenne / maximum |
| --- | --- | --- | ---: | ---: | ---: | ---: |
| `fender` | `dent` / `élevée` | repair | 0 | 150 / 250 / 400 | 100 / 220 / 350 | 250 / 470 / 750 |
| `front_door` | `scratch` / `faible` | repair | 0 | 80 / 140 / 220 | 120 / 220 / 350 | 200 / 360 / 570 |

The scenario totals are therefore:

- **Minimum:** 250 + 200 = **450 TND**
- **Moyenne:** 470 + 360 = **830 TND**
- **Maximum:** 750 + 570 = **1320 TND**

The same fixture's `recommended_total` and root `estimated_cost` are 950 TND
(750 for the high-severity fender plus 200 for the low-severity door). That
severity-selected value explains the former standalone 950 TND display; it is
not the estimator's Moyenne scenario.

All values above come from the checked-in fixture, active repair rules, and
current estimator formulas. The result remains an indicative prototype
estimate, not an insurer quotation: **Estimation indicative à confirmer par un
expert.**
