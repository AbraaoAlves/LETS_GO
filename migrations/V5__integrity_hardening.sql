-- Integrity hardening (code review 2026-11-30, issues 2, 4 and 5).

-- 1. Importer lookup keys are real keys. The CSV importer resolves projects by
-- title and experiments by (project title, experiment title); without these
-- keys a re-import silently duplicates rows and later lookups turn ambiguous.

ALTER TABLE projects
  ADD CONSTRAINT projects_title_key UNIQUE (title);

ALTER TABLE experiments
  ADD CONSTRAINT experiments_project_id_title_key UNIQUE (project_id, title);

-- 2. Lineage is append-only. A new row's parent must already exist (FK), and
-- the edge can never be rewired afterwards. Insert-only edges whose target
-- already exists cannot form a cycle, so no recursive check is needed.
--
-- The self-reference CHECKs from V2 (experiments_no_direct_self_predecessor,
-- samples_no_direct_self_parent) stay as defence in depth. With identity ids
-- and no UPDATE of the edge, they can only fire on an INSERT that supplies its
-- own id via OVERRIDING SYSTEM VALUE.

CREATE FUNCTION prevent_lineage_rewire()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  -- TG_ARGV[0] names the lineage column; the trigger's WHEN clause has
  -- already established that it changed.
  RAISE EXCEPTION '%.% is append-only, so lineage cannot be rewired (row %)',
    TG_TABLE_NAME, TG_ARGV[0], OLD.id;
END;
$$;

CREATE TRIGGER experiments_lineage_is_append_only
BEFORE UPDATE OF predecessor_experiment_id ON experiments
FOR EACH ROW
WHEN (OLD.predecessor_experiment_id IS DISTINCT FROM NEW.predecessor_experiment_id)
EXECUTE FUNCTION prevent_lineage_rewire('predecessor_experiment_id');

CREATE TRIGGER samples_lineage_is_append_only
BEFORE UPDATE OF parent_sample_id ON samples
FOR EACH ROW
WHEN (OLD.parent_sample_id IS DISTINCT FROM NEW.parent_sample_id)
EXECUTE FUNCTION prevent_lineage_rewire('parent_sample_id');

COMMENT ON CONSTRAINT experiments_no_direct_self_predecessor ON experiments IS
  'Defence in depth: only reachable via INSERT … OVERRIDING SYSTEM VALUE; lineage UPDATEs are blocked by experiments_lineage_is_append_only.';
COMMENT ON CONSTRAINT samples_no_direct_self_parent ON samples IS
  'Defence in depth: only reachable via INSERT … OVERRIDING SYSTEM VALUE; lineage UPDATEs are blocked by samples_lineage_is_append_only.';

-- 3. Terminal projects stay terminal: completed and cancelled are final.

CREATE FUNCTION prevent_terminal_project_transition()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  RAISE EXCEPTION 'project % is %, a terminal status, so it cannot become %',
    OLD.id, OLD.status, NEW.status;
END;
$$;

CREATE TRIGGER projects_terminal_status_is_final
BEFORE UPDATE OF status ON projects
FOR EACH ROW
WHEN (OLD.status IN ('completed', 'cancelled')
      AND NEW.status IS DISTINCT FROM OLD.status)
EXECUTE FUNCTION prevent_terminal_project_transition();

-- 4. The freeze survives concurrency, and covers experiment edits.
--
-- A plain SELECT reads the last committed status. If another transaction has
-- completed the project but not yet committed, the trigger sees 'active' and
-- lets the write through; both commit, and a row lands in a completed project.
-- SERIALIZABLE does not help: "write, then complete" is a valid serial order.
-- FOR SHARE conflicts with the row lock taken by UPDATE projects, so the
-- trigger waits for that transaction and then re-reads the committed status.
-- (The FK check only takes FOR KEY SHARE, which a status UPDATE does not block.)

CREATE OR REPLACE FUNCTION enforce_writable_project_for_measurement()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  project_state project_status;
BEGIN
  SELECT p.status
    INTO project_state
    FROM experiments e
    JOIN projects p ON p.id = e.project_id
   WHERE e.id = NEW.experiment_id
     FOR SHARE OF p;

  IF project_state IN ('completed', 'cancelled') THEN
    RAISE EXCEPTION 'experiment % belongs to a % project, so new measurements are not allowed',
      NEW.experiment_id, project_state;
  END IF;

  RETURN NEW;
END;
$$;

-- INSERT keeps V3's message. UPDATE and DELETE check the old project, and an
-- UPDATE also checks the new one, so an experiment can neither be edited
-- inside, moved out of, nor moved into a terminal project. Rows are locked in
-- id order so two concurrent moves between the same projects cannot deadlock.

CREATE OR REPLACE FUNCTION enforce_writable_project_for_experiment()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  project record;
BEGIN
  FOR project IN
    SELECT id, status
      FROM projects
     WHERE id IN (
             CASE WHEN TG_OP <> 'INSERT' THEN OLD.project_id END,
             CASE WHEN TG_OP <> 'DELETE' THEN NEW.project_id END
           )
     ORDER BY id
       FOR SHARE
  LOOP
    IF project.status IN ('completed', 'cancelled') THEN
      IF TG_OP = 'INSERT' THEN
        RAISE EXCEPTION 'project % is %, so new experiments are not allowed',
          project.id, project.status;
      END IF;
      RAISE EXCEPTION 'project % is %, so its experiments are frozen',
        project.id, project.status;
    END IF;
  END LOOP;

  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER experiments_require_writable_project ON experiments;

CREATE TRIGGER experiments_require_writable_project
BEFORE INSERT OR UPDATE OR DELETE ON experiments
FOR EACH ROW
EXECUTE FUNCTION enforce_writable_project_for_experiment();
