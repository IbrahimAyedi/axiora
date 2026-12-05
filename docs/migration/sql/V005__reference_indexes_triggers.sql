SET LOCAL search_path = axiora, pg_catalog;
-- Reference data copied from the active Flutter form; no user data.
INSERT INTO circumstances(code,sort_order,label_fr) VALUES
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
CREATE TRIGGER users_touch BEFORE UPDATE ON users FOR EACH ROW EXECUTE FUNCTION touch_updated_at();
CREATE TRIGGER driver_profiles_touch BEFORE UPDATE ON driver_profiles FOR EACH ROW EXECUTE FUNCTION touch_updated_at();
CREATE TRIGGER vehicle_profiles_touch BEFORE UPDATE ON vehicle_profiles FOR EACH ROW EXECUTE FUNCTION touch_updated_at();
CREATE TRIGGER insurance_profiles_touch BEFORE UPDATE ON insurance_profiles FOR EACH ROW EXECUTE FUNCTION touch_updated_at();
CREATE TRIGGER user_primary_profiles_touch BEFORE UPDATE ON user_primary_profiles FOR EACH ROW EXECUTE FUNCTION touch_updated_at();
CREATE TRIGGER insurance_user_links_touch BEFORE UPDATE ON insurance_user_links FOR EACH ROW EXECUTE FUNCTION touch_updated_at();
CREATE TRIGGER insurance_change_requests_touch BEFORE UPDATE ON insurance_change_requests FOR EACH ROW EXECUTE FUNCTION touch_updated_at();
CREATE TRIGGER document_scans_touch BEFORE UPDATE ON document_scans FOR EACH ROW EXECUTE FUNCTION touch_updated_at();
CREATE TRIGGER constats_touch BEFORE UPDATE ON constats FOR EACH ROW EXECUTE FUNCTION touch_updated_at();
CREATE TRIGGER constat_parties_touch BEFORE UPDATE ON constat_parties FOR EACH ROW EXECUTE FUNCTION touch_updated_at();
CREATE TRIGGER official_forms_touch BEFORE UPDATE ON official_forms FOR EACH ROW EXECUTE FUNCTION touch_updated_at();
CREATE TRIGGER official_form_parties_touch BEFORE UPDATE ON official_form_parties FOR EACH ROW EXECUTE FUNCTION touch_updated_at();
CREATE TRIGGER constat_revisions_immutable BEFORE UPDATE OR DELETE ON constat_revisions FOR EACH ROW EXECUTE FUNCTION immutable_row();
CREATE TRIGGER constat_admin_decisions_immutable BEFORE UPDATE OR DELETE ON constat_admin_decisions FOR EACH ROW EXECUTE FUNCTION immutable_row();
CREATE TRIGGER workflow_events_immutable BEFORE UPDATE OR DELETE ON workflow_events FOR EACH ROW EXECUTE FUNCTION immutable_row();
CREATE TRIGGER api_idempotency_immutable BEFORE UPDATE OR DELETE ON api_idempotency FOR EACH ROW EXECUTE FUNCTION immutable_row();
CREATE TRIGGER constat_parties_lock BEFORE INSERT OR UPDATE OR DELETE ON constat_parties FOR EACH ROW EXECUTE FUNCTION lock_constat_parent();
CREATE TRIGGER constat_revisions_lock BEFORE INSERT OR UPDATE OR DELETE ON constat_revisions FOR EACH ROW EXECUTE FUNCTION lock_constat_parent();
CREATE TRIGGER constat_corrections_lock BEFORE INSERT OR UPDATE OR DELETE ON constat_corrections FOR EACH ROW EXECUTE FUNCTION lock_constat_parent();
CREATE TRIGGER official_forms_lock BEFORE INSERT OR UPDATE OR DELETE ON official_forms FOR EACH ROW EXECUTE FUNCTION lock_constat_parent();
CREATE TRIGGER official_form_parties_lock BEFORE INSERT OR UPDATE OR DELETE ON official_form_parties FOR EACH ROW EXECUTE FUNCTION lock_constat_parent();
CREATE TRIGGER constat_party_circumstances_lock BEFORE INSERT OR UPDATE OR DELETE ON constat_party_circumstances FOR EACH ROW EXECUTE FUNCTION lock_constat_parent();
CREATE TRIGGER constat_witnesses_lock BEFORE INSERT OR UPDATE OR DELETE ON constat_witnesses FOR EACH ROW EXECUTE FUNCTION lock_constat_parent();
CREATE TRIGGER constat_scan_links_lock BEFORE INSERT OR UPDATE OR DELETE ON constat_scan_links FOR EACH ROW EXECUTE FUNCTION lock_constat_parent();
CREATE TRIGGER constat_admin_decisions_lock BEFORE INSERT OR UPDATE OR DELETE ON constat_admin_decisions FOR EACH ROW EXECUTE FUNCTION lock_constat_parent();
CREATE UNIQUE INDEX constats_request_idx ON constats(owner_uid,client_request_id) WHERE client_request_id IS NOT NULL;
CREATE INDEX constats_owner_date_idx ON constats(owner_uid,created_at DESC,id);
CREATE INDEX constats_queue_idx ON constats(status,approval_status,submitted_at,owner_uid,id);
CREATE INDEX parties_inbox_idx ON constat_parties(user_uid,side,owner_uid,constat_id);
CREATE INDEX scans_date_idx ON document_scans(owner_uid,created_at DESC,id);
CREATE INDEX evidence_reconcile_idx ON evidence_files(state,created_at);
CREATE INDEX insurance_review_idx ON insurance_change_requests(status,created_at,id);
CREATE INDEX insurance_user_date_idx ON insurance_change_requests(user_uid,created_at DESC);
CREATE INDEX analysis_scan_date_idx ON ai_analyses(owner_uid,scan_id,created_at DESC);
CREATE INDEX analysis_pending_idx ON ai_analyses(status,created_at) WHERE status IN ('pending','processing');
CREATE INDEX events_constat_date_idx ON workflow_events(owner_uid,constat_id,created_at,id);
CREATE INDEX events_insurance_date_idx ON workflow_events(insurance_request_id,created_at);
CREATE INDEX notifications_date_idx ON notifications(recipient_uid,created_at DESC,id);
CREATE INDEX notifications_unread_idx ON notifications(recipient_uid,created_at DESC) WHERE read_at IS NULL;
CREATE INDEX sessions_user_expiry_idx ON auth_sessions(user_uid,expires_at);
CREATE INDEX sessions_family_idx ON auth_sessions(family_id);
CREATE INDEX tokens_expiry_idx ON auth_action_tokens(expires_at);
CREATE INDEX outbox_available_idx ON outbox_events(available_at,id) WHERE status IN ('pending','failed');
CREATE INDEX outbox_lease_idx ON outbox_events(lease_until) WHERE status = 'processing';
CREATE INDEX insurance_changed_request_idx ON insurance_user_links(changed_by_request_id);
CREATE INDEX constats_current_revision_idx ON constats(owner_uid,id,current_revision);
CREATE INDEX document_scans_fk_1_idx ON document_scans(owner_uid,file_id);
CREATE INDEX driver_profiles_fk_1_idx ON driver_profiles(owner_uid,document_scan_id);
CREATE INDEX insurance_profiles_fk_1_idx ON insurance_profiles(owner_uid,document_scan_id);
CREATE INDEX vehicle_profiles_fk_1_idx ON vehicle_profiles(owner_uid,document_scan_id);
CREATE INDEX vehicle_profiles_fk_2_idx ON vehicle_profiles(owner_uid,insurance_profile_id);
CREATE INDEX user_primary_profiles_fk_1_idx ON user_primary_profiles(owner_uid,driver_profile_id);
CREATE INDEX user_primary_profiles_fk_2_idx ON user_primary_profiles(owner_uid,vehicle_profile_id);
CREATE INDEX user_primary_profiles_fk_3_idx ON user_primary_profiles(owner_uid,insurance_profile_id);
CREATE INDEX insurance_user_links_fk_1_idx ON insurance_user_links(owner_uid);
CREATE INDEX insurance_user_links_fk_2_idx ON insurance_user_links(replaced_by);
CREATE INDEX insurance_change_requests_fk_2_idx ON insurance_change_requests(old_normalized_number);
CREATE INDEX insurance_change_requests_fk_3_idx ON insurance_change_requests(reviewed_by);
CREATE INDEX scan_profile_links_fk_2_idx ON scan_profile_links(owner_uid,driver_profile_id);
CREATE INDEX scan_profile_links_fk_3_idx ON scan_profile_links(owner_uid,vehicle_profile_id);
CREATE INDEX scan_profile_links_fk_4_idx ON scan_profile_links(owner_uid,insurance_profile_id);
CREATE INDEX constat_revisions_fk_2_idx ON constat_revisions(created_by);
CREATE INDEX constat_parties_fk_2_idx ON constat_parties(profile_owner_uid,driver_profile_id);
CREATE INDEX constat_parties_fk_3_idx ON constat_parties(profile_owner_uid,vehicle_profile_id);
CREATE INDEX constat_parties_fk_4_idx ON constat_parties(profile_owner_uid,insurance_profile_id);
CREATE INDEX constat_parties_fk_5_idx ON constat_parties(owner_uid,constat_id,confirmed_revision);
CREATE INDEX constat_parties_fk_8_idx ON constat_parties(completed_by);
CREATE INDEX constat_parties_fk_9_idx ON constat_parties(confirmed_by);
CREATE INDEX constat_parties_fk_10_idx ON constat_parties(rejected_by);
CREATE INDEX constat_corrections_fk_2_idx ON constat_corrections(owner_uid,constat_id,base_revision);
CREATE INDEX constat_corrections_fk_3_idx ON constat_corrections(owner_uid,constat_id,resolved_revision);
CREATE INDEX constat_corrections_fk_4_idx ON constat_corrections(requested_by);
CREATE INDEX constat_corrections_fk_5_idx ON constat_corrections(resolved_by);
CREATE INDEX constat_party_circumstances_fk_2_idx ON constat_party_circumstances(circumstance_code);
CREATE INDEX constat_scan_links_fk_2_idx ON constat_scan_links(owner_uid,scan_id);
CREATE INDEX constat_scan_links_fk_3_idx ON constat_scan_links(owner_uid,constat_id,linked_revision);
CREATE INDEX auth_sessions_fk_1_idx ON auth_sessions(user_uid,replaced_by);
CREATE INDEX auth_action_tokens_fk_1_idx ON auth_action_tokens(user_uid);
CREATE INDEX admin_mfa_factors_fk_1_idx ON admin_mfa_factors(user_uid);
CREATE INDEX api_idempotency_fk_1_idx ON api_idempotency(owner_uid,constat_id);
CREATE INDEX constat_admin_decisions_fk_2_idx ON constat_admin_decisions(owner_uid,constat_id,revision);
CREATE INDEX constat_admin_decisions_fk_3_idx ON constat_admin_decisions(reviewed_by);
CREATE INDEX constat_admin_decisions_fk_4_idx ON constat_admin_decisions(idempotency_record_id);
CREATE INDEX workflow_events_fk_3_idx ON workflow_events(actor_uid);
CREATE INDEX notifications_fk_1_idx ON notifications(owner_uid,constat_id);
CREATE INDEX notifications_fk_3_idx ON notifications(insurance_request_id);
CREATE INDEX notifications_fk_4_idx ON notifications(event_id);
