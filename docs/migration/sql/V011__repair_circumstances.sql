-- V011: restore only the reference values from V005, within a transaction.
-- The caller verifies the target, baseline and V008-V010, then journals this file
-- and its SHA-256 in schema_migrations in the same transaction.
SET LOCAL search_path = pg_catalog;
LOCK TABLE axiora.circumstances IN SHARE ROW EXCLUSIVE MODE;

CREATE TEMP TABLE axiora_v011_expected (
 code text PRIMARY KEY,
 sort_order integer NOT NULL UNIQUE CHECK (sort_order BETWEEN 1 AND 17),
 label_fr text NOT NULL
) ON COMMIT DROP;

INSERT INTO pg_temp.axiora_v011_expected(code,sort_order,label_fr) VALUES
 ('PARKED',1,'En stationnement'),
 ('LEAVING_PARKING',2,'Quittait un stationnement'),
 ('ENTERING_PARKING',3,'Prenait un stationnement'),
 ('EXITING_PRIVATE_PLACE',4,'Sortait d''un parking ou d''un lieu privé'),
 ('ENTERING_PRIVATE_PLACE',5,'S''engageait dans un parking ou un lieu privé'),
 ('STOPPED_IN_TRAFFIC',6,'Arrêt de circulation'),
 ('SAME_LANE_SIDESWIPE',7,'Frottement sans changement de file'),
 ('REAR_END_SAME_LANE',8,'Heurtait à l''arrière sur la même file'),
 ('SAME_DIRECTION_DIFFERENT_LANE',9,'Roulait dans le même sens sur une file différente'),
 ('CHANGING_LANE',10,'Changeait de file'),
 ('OVERTAKING',11,'Doublait'),
 ('TURNING_RIGHT',12,'Virait à droite'),
 ('TURNING_LEFT',13,'Virait à gauche'),
 ('REVERSING',14,'Reculait'),
 ('ENTERING_ONCOMING_LANE',15,'Empiétait sur la chaussée du sens inverse'),
 ('COMING_FROM_RIGHT_AT_JUNCTION',16,'Venait de droite dans un carrefour'),
 ('FAILED_TO_OBSERVE_PRIORITY',17,'N''avait pas observé un signal de priorité');

DO $$
BEGIN
 IF EXISTS (
   SELECT code,sort_order,label_fr FROM axiora.circumstances
   EXCEPT SELECT code,sort_order,label_fr FROM pg_temp.axiora_v011_expected
 ) THEN
   RAISE EXCEPTION 'V011: divergent circumstance references; reconcile before retrying' USING ERRCODE = '23514';
 END IF;
END $$;

INSERT INTO axiora.circumstances (code,sort_order,label_fr)
SELECT e.code,e.sort_order,e.label_fr FROM pg_temp.axiora_v011_expected e
WHERE NOT EXISTS (SELECT 1 FROM axiora.circumstances c WHERE c.code = e.code)
ORDER BY e.sort_order;

DO $$
BEGIN
 IF (SELECT count(*) FROM axiora.circumstances) <> 17 OR EXISTS (
   SELECT code,sort_order,label_fr FROM pg_temp.axiora_v011_expected
   EXCEPT SELECT code,sort_order,label_fr FROM axiora.circumstances
 ) THEN
   RAISE EXCEPTION 'V011: reference repair postcondition failed' USING ERRCODE = '23514';
 END IF;
END $$;
