-- Driver onboarding extension for the existing Local Market schema.
-- Apply only after reviewing the base schema and configuring private storage/RLS policies.

CREATE TABLE driver_applications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL UNIQUE REFERENCES users(id) ON DELETE CASCADE,
  service_area_id uuid REFERENCES service_areas(id),
  residential_area text NOT NULL,
  vehicle_type text NOT NULL,
  registration_plate text NOT NULL,
  has_valid_drivers_licence boolean NOT NULL DEFAULT false,
  availability_notes text,
  application_status text NOT NULL DEFAULT 'pending'
    CHECK (application_status IN ('pending','under_review','approved','rejected','withdrawn')),
  submitted_at timestamptz NOT NULL DEFAULT now(),
  reviewed_by uuid REFERENCES users(id),
  reviewed_at timestamptz,
  review_notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE driver_documents (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  application_id uuid NOT NULL REFERENCES driver_applications(id) ON DELETE CASCADE,
  document_type text NOT NULL
    CHECK (document_type IN ('identity_document','drivers_licence','vehicle_registration','proof_of_address','other')),
  storage_object_path text NOT NULL UNIQUE,
  review_status text NOT NULL DEFAULT 'pending'
    CHECK (review_status IN ('pending','accepted','rejected')),
  uploaded_at timestamptz NOT NULL DEFAULT now(),
  reviewed_by uuid REFERENCES users(id),
  reviewed_at timestamptz,
  review_note text
);

CREATE INDEX idx_driver_applications_status_created
  ON driver_applications(application_status, submitted_at DESC);
CREATE INDEX idx_driver_documents_application
  ON driver_documents(application_id);

-- Important implementation rules:
-- 1. Keep identity and vehicle documents in a private storage bucket.
-- 2. Enforce row-level security: applicants may read/update only their own pending application;
--    only authorised admins may review applications and documents.
-- 3. Never allow a browser client to set users.role='driver' or drivers.verification_status='approved'.
-- 4. On admin approval, use a server-side transaction to create/update the drivers row,
--    set users.role='driver', and set drivers.verification_status='approved'.
-- 5. Validate document types, file size, MIME type and ownership on the server.
-- 6. Do not expose storage_object_path as a public URL; issue short-lived signed URLs to authorised reviewers.
