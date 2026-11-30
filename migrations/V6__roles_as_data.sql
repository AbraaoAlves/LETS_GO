-- F1: researcher roles are data, like measurement_types. Adding a role (for
-- example postdoc) is an INSERT, not a migration. The column changes from an
-- enum to text plus an FK; the type change rewrites researchers once.

CREATE TABLE researcher_roles (
  role text PRIMARY KEY,
  description text NOT NULL
);

INSERT INTO researcher_roles (role, description) VALUES
  ('principal_investigator', 'Principal investigator'),
  ('lab_technician', 'Lab technician'),
  ('graduate_student', 'Graduate student');

ALTER TABLE researchers
  ALTER COLUMN role TYPE text USING role::text;

ALTER TABLE researchers
  ADD CONSTRAINT researchers_role_fkey
  FOREIGN KEY (role) REFERENCES researcher_roles (role);

DROP TYPE researcher_role;

-- An index on the referencing side of an FK mainly speeds DELETE or key
-- UPDATE on the referenced table; measurement_types changes only when a new
-- technique is registered. A query that filters measurements by type wants a
-- composite or partial index shaped for that query, not this one.
DROP INDEX measurements_measurement_type_idx;
