-- Dash Express production-derived schema baseline.

-- Catalog snapshot taken from the active Supabase project on 2027-01-01.

-- Schema only: no customer/order/payment/auth rows, uploaded files, secrets, or bucket objects.

-- For a fresh local Supabase database only. NEVER apply or push this baseline to the existing production project.

BEGIN;

SET LOCAL search_path = public, extensions;

SET LOCAL check_function_bodies = off;

CREATE SCHEMA IF NOT EXISTS extensions;

CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;

CREATE EXTENSION IF NOT EXISTS "uuid-ossp" WITH SCHEMA extensions;

CREATE SCHEMA IF NOT EXISTS private;

-- Remove inherited global function defaults as well: schema-level REVOKE cannot
-- cancel privileges granted by a global default ACL.
ALTER DEFAULT PRIVILEGES FOR ROLE postgres
  REVOKE ALL ON FUNCTIONS FROM PUBLIC, anon, authenticated, service_role;

-- Supabase local defaults can be broader than the active production project's
-- postgres defaults. Normalize public/private defaults before creating objects.
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
  REVOKE ALL ON TABLES FROM anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
  REVOKE ALL ON SEQUENCES FROM anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
  REVOKE ALL ON FUNCTIONS FROM PUBLIC, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA private
  REVOKE ALL ON FUNCTIONS FROM PUBLIC, anon, authenticated, service_role;

CREATE TYPE public.account_role AS ENUM ('customer', 'merchant_owner', 'merchant_staff', 'driver', 'admin');

CREATE TYPE public.order_status AS ENUM ('pending_payment', 'placed', 'accepted', 'preparing', 'ready_for_pickup', 'assigned', 'picked_up', 'in_transit', 'delivered', 'cancelled', 'failed');

CREATE TYPE public.payment_status AS ENUM ('pending', 'authorized', 'paid', 'failed', 'refunded', 'partially_refunded');

CREATE SEQUENCE public.orders_order_number_seq INCREMENT BY 1 MINVALUE 1 MAXVALUE 9223372036854775807 START WITH 1 CACHE 1 NO CYCLE;

CREATE TABLE public.commissions (id uuid DEFAULT gen_random_uuid() NOT NULL, merchant_id uuid NOT NULL, order_id uuid NOT NULL, rate_basis_points integer NOT NULL, amount_cents integer NOT NULL, created_at timestamp with time zone DEFAULT now() NOT NULL);

CREATE TABLE public.customer_addresses (id uuid DEFAULT gen_random_uuid() NOT NULL, user_id uuid, label text, recipient_name text NOT NULL, phone text NOT NULL, address_line text NOT NULL, suburb text, city text, province text, postal_code text, latitude numeric(10,7), longitude numeric(10,7), delivery_instructions text, created_at timestamp with time zone DEFAULT now() NOT NULL);

CREATE TABLE public.customer_profiles (user_id uuid NOT NULL, full_name text NOT NULL, phone text NOT NULL, address_line text, gate_number text, delivery_area text, latitude numeric(10,7), longitude numeric(10,7), updated_at timestamp with time zone DEFAULT now() NOT NULL);

CREATE TABLE public.deliveries (id uuid DEFAULT gen_random_uuid() NOT NULL, order_id uuid NOT NULL, driver_id uuid, assigned_at timestamp with time zone, picked_up_at timestamp with time zone, delivered_at timestamp with time zone, proof_of_delivery_url text, delivery_notes text, created_at timestamp with time zone DEFAULT now() NOT NULL);

CREATE TABLE public.delivery_area_admin_notification_reads (notification_id uuid NOT NULL, admin_user_id uuid NOT NULL, read_at timestamp with time zone DEFAULT now() NOT NULL);

CREATE TABLE public.delivery_area_admin_notifications (id uuid DEFAULT gen_random_uuid() NOT NULL, store_id uuid NOT NULL, notification_type text NOT NULL, title text NOT NULL, message text NOT NULL, metadata jsonb DEFAULT '{}'::jsonb NOT NULL, created_at timestamp with time zone DEFAULT now() NOT NULL);

CREATE TABLE public.delivery_area_aliases (id uuid DEFAULT gen_random_uuid() NOT NULL, delivery_area_fee_id uuid NOT NULL, alias_name text NOT NULL, alias_key text GENERATED ALWAYS AS (lower(regexp_replace(TRIM(BOTH FROM alias_name), '[[:space:]]+'::text, ' '::text, 'g'::text))) STORED, created_at timestamp with time zone DEFAULT now() NOT NULL, created_by uuid);

CREATE TABLE public.delivery_area_fees (id uuid DEFAULT gen_random_uuid() NOT NULL, area_name text NOT NULL, area_key text GENERATED ALWAYS AS (lower(regexp_replace(TRIM(BOTH FROM area_name), '\\s+'::text, ' '::text, 'g'::text))) STORED, fee_cents integer NOT NULL, is_active boolean DEFAULT true NOT NULL, updated_at timestamp with time zone DEFAULT now() NOT NULL, updated_by uuid, centre_latitude numeric(10,7), centre_longitude numeric(10,7));

CREATE TABLE public.driver_applications (id uuid DEFAULT gen_random_uuid() NOT NULL, user_id uuid NOT NULL, service_area_id uuid, residential_area text NOT NULL, vehicle_type text NOT NULL, registration_plate text NOT NULL, has_valid_drivers_licence boolean DEFAULT false NOT NULL, availability_notes text, application_status text DEFAULT 'pending'::text NOT NULL, submitted_at timestamp with time zone DEFAULT now() NOT NULL, reviewed_by uuid, reviewed_at timestamp with time zone, review_notes text, created_at timestamp with time zone DEFAULT now() NOT NULL, updated_at timestamp with time zone DEFAULT now() NOT NULL);

CREATE TABLE public.driver_documents (id uuid DEFAULT gen_random_uuid() NOT NULL, application_id uuid NOT NULL, document_type text NOT NULL, storage_object_path text NOT NULL, review_status text DEFAULT 'pending'::text NOT NULL, uploaded_at timestamp with time zone DEFAULT now() NOT NULL, reviewed_by uuid, reviewed_at timestamp with time zone, review_note text);

CREATE TABLE public.driver_earnings (id uuid DEFAULT gen_random_uuid() NOT NULL, order_id uuid NOT NULL, driver_id uuid NOT NULL, amount_cents integer NOT NULL, status text DEFAULT 'outstanding'::text NOT NULL, paid_at timestamp with time zone, payout_reference text, created_at timestamp with time zone DEFAULT now() NOT NULL);

CREATE TABLE public.drivers (id uuid DEFAULT gen_random_uuid() NOT NULL, user_id uuid NOT NULL, verification_status text DEFAULT 'pending'::text NOT NULL, vehicle_type text, registration_plate text, is_available boolean DEFAULT false NOT NULL, created_at timestamp with time zone DEFAULT now() NOT NULL, updated_at timestamp with time zone DEFAULT now() NOT NULL);

CREATE TABLE public.eft_bank_settings (singleton boolean DEFAULT true NOT NULL, account_holder text DEFAULT ''::text NOT NULL, bank_name text DEFAULT ''::text NOT NULL, account_number text DEFAULT ''::text NOT NULL, account_type text DEFAULT ''::text NOT NULL, branch_code text DEFAULT ''::text NOT NULL, payment_instructions text DEFAULT 'Use your Dash Express order number as the EFT payment reference.'::text NOT NULL, is_configured boolean DEFAULT false NOT NULL, updated_at timestamp with time zone DEFAULT now() NOT NULL, updated_by uuid);

CREATE TABLE public.merchant_applications (id uuid DEFAULT gen_random_uuid() NOT NULL, user_id uuid NOT NULL, business_name text NOT NULL, merchant_type text NOT NULL, food_category text NOT NULL, contact_person text NOT NULL, contact_phone text NOT NULL, contact_email text NOT NULL, street_address text NOT NULL, area text NOT NULL, city text DEFAULT 'Thohoyandou'::text NOT NULL, business_description text, registration_status text DEFAULT 'not_registered'::text NOT NULL, registration_number text, operating_days text[] DEFAULT '{}'::text[] NOT NULL, opening_time time without time zone, closing_time time without time zone, application_status text DEFAULT 'pending'::text NOT NULL, review_notes text, reviewed_by uuid, reviewed_at timestamp with time zone, merchant_id uuid, store_id uuid, submitted_at timestamp with time zone DEFAULT now() NOT NULL, updated_at timestamp with time zone DEFAULT now() NOT NULL);

CREATE TABLE public.merchant_notifications (id uuid DEFAULT gen_random_uuid() NOT NULL, recipient_user_id uuid NOT NULL, store_id uuid NOT NULL, notification_type text NOT NULL, title text NOT NULL, message text NOT NULL, metadata jsonb DEFAULT '{}'::jsonb NOT NULL, created_at timestamp with time zone DEFAULT now() NOT NULL, read_at timestamp with time zone);

CREATE TABLE public.merchant_payout_items (id uuid DEFAULT gen_random_uuid() NOT NULL, payout_id uuid NOT NULL, order_id uuid NOT NULL, amount_cents integer NOT NULL, created_at timestamp with time zone DEFAULT now() NOT NULL);

CREATE TABLE public.merchant_payouts (id uuid DEFAULT gen_random_uuid() NOT NULL, merchant_id uuid NOT NULL, amount_cents integer DEFAULT 0 NOT NULL, order_count integer DEFAULT 0 NOT NULL, payout_reference text NOT NULL, paid_at timestamp with time zone DEFAULT now() NOT NULL, created_by uuid, created_at timestamp with time zone DEFAULT now() NOT NULL);

CREATE TABLE public.merchants (id uuid DEFAULT gen_random_uuid() NOT NULL, owner_user_id uuid NOT NULL, legal_name text NOT NULL, trading_name text NOT NULL, registration_number text, verification_status text DEFAULT 'pending'::text NOT NULL, created_at timestamp with time zone DEFAULT now() NOT NULL, merchant_type text DEFAULT 'restaurant'::text NOT NULL, contact_person text, contact_email text);

CREATE TABLE public.order_events (id uuid DEFAULT gen_random_uuid() NOT NULL, order_id uuid NOT NULL, actor_user_id uuid, from_status order_status, to_status order_status NOT NULL, note text, created_at timestamp with time zone DEFAULT now() NOT NULL);

CREATE TABLE public.order_financial_ledger (id uuid DEFAULT gen_random_uuid() NOT NULL, order_id uuid NOT NULL, merchant_id uuid NOT NULL, food_subtotal_cents integer NOT NULL, service_fee_cents integer NOT NULL, delivery_fee_cents integer NOT NULL, driver_earning_cents integer NOT NULL, delivery_margin_cents integer NOT NULL, payment_provider text DEFAULT 'not_configured'::text NOT NULL, provider_payment_reference text, payment_state text DEFAULT 'not_integrated'::text NOT NULL, fulfilment_state text DEFAULT 'awaiting_fulfilment'::text NOT NULL, driver_payout_state text DEFAULT 'not_due'::text NOT NULL, created_at timestamp with time zone DEFAULT now() NOT NULL, updated_at timestamp with time zone DEFAULT now() NOT NULL);

CREATE TABLE public.order_items (id uuid DEFAULT gen_random_uuid() NOT NULL, order_id uuid NOT NULL, product_id uuid, product_name_snapshot text NOT NULL, unit_price_cents integer NOT NULL, quantity integer NOT NULL, selected_options jsonb DEFAULT '[]'::jsonb NOT NULL, line_total_cents integer NOT NULL);

CREATE TABLE public.order_refunds (id uuid DEFAULT gen_random_uuid() NOT NULL, order_id uuid NOT NULL, payment_id uuid NOT NULL, amount_cents integer NOT NULL, reason text NOT NULL, status text DEFAULT 'pending'::text NOT NULL, requested_at timestamp with time zone DEFAULT now() NOT NULL, refunded_at timestamp with time zone, bank_transfer_reference text, recorded_by uuid, approved_at timestamp with time zone, approved_by uuid);

CREATE TABLE public.orders (id uuid DEFAULT gen_random_uuid() NOT NULL, order_number bigint DEFAULT nextval('orders_order_number_seq'::regclass) NOT NULL, customer_id uuid, store_id uuid NOT NULL, address_id uuid NOT NULL, status order_status DEFAULT 'placed'::order_status NOT NULL, currency character(3) DEFAULT 'ZAR'::bpchar NOT NULL, subtotal_cents integer NOT NULL, delivery_fee_cents integer NOT NULL, service_fee_cents integer DEFAULT 0 NOT NULL, discount_cents integer DEFAULT 0 NOT NULL, total_cents integer NOT NULL, customer_note text, created_at timestamp with time zone DEFAULT now() NOT NULL, updated_at timestamp with time zone DEFAULT now() NOT NULL, guest_name text, guest_phone text, guest_email text, guest_access_token uuid DEFAULT gen_random_uuid() NOT NULL, delivery_area text, delivery_instructions text, delivery_pin_hash text, delivery_pin_verified_at timestamp with time zone, delivery_pin_attempts integer DEFAULT 0 NOT NULL, delivery_pin text, service_fee_rate_basis_points integer, driver_earning_cents_snapshot integer, payment_method text DEFAULT 'legacy'::text NOT NULL);

CREATE TABLE public.payments (id uuid DEFAULT gen_random_uuid() NOT NULL, order_id uuid NOT NULL, provider text NOT NULL, provider_reference text, status payment_status DEFAULT 'pending'::payment_status NOT NULL, amount_cents integer NOT NULL, currency character(3) DEFAULT 'ZAR'::bpchar NOT NULL, created_at timestamp with time zone DEFAULT now() NOT NULL, bank_statement_reference text, verified_by uuid, verified_at timestamp with time zone);

CREATE TABLE public.payouts (id uuid DEFAULT gen_random_uuid() NOT NULL, merchant_id uuid, driver_id uuid, amount_cents integer NOT NULL, status text DEFAULT 'pending'::text NOT NULL, provider_reference text, created_at timestamp with time zone DEFAULT now() NOT NULL);

CREATE TABLE public.platform_financial_settings (singleton boolean DEFAULT true NOT NULL, service_fee_basis_points integer DEFAULT 1000 NOT NULL, driver_earning_cents integer DEFAULT 2000 NOT NULL, updated_at timestamp with time zone DEFAULT now() NOT NULL, updated_by uuid);

CREATE TABLE public.product_categories (id uuid DEFAULT gen_random_uuid() NOT NULL, parent_id uuid, name text NOT NULL, slug text NOT NULL, regulated boolean DEFAULT false NOT NULL);

CREATE TABLE public.product_options (id uuid DEFAULT gen_random_uuid() NOT NULL, product_id uuid NOT NULL, name text NOT NULL, required boolean DEFAULT false NOT NULL, options jsonb DEFAULT '[]'::jsonb NOT NULL);

CREATE TABLE public.products (id uuid DEFAULT gen_random_uuid() NOT NULL, store_id uuid NOT NULL, category_id uuid, name text NOT NULL, description text, sku text, price_cents integer NOT NULL, image_url text, is_available boolean DEFAULT true NOT NULL, stock_quantity integer, created_at timestamp with time zone DEFAULT now() NOT NULL);

CREATE TABLE public.service_areas (id uuid DEFAULT gen_random_uuid() NOT NULL, name text NOT NULL, boundary_geojson jsonb, is_active boolean DEFAULT true NOT NULL, created_at timestamp with time zone DEFAULT now() NOT NULL);

CREATE TABLE public.staff_account_status_events (id uuid DEFAULT gen_random_uuid() NOT NULL, staff_user_id uuid NOT NULL, changed_by uuid NOT NULL, old_is_active boolean NOT NULL, new_is_active boolean NOT NULL, reason text NOT NULL, created_at timestamp with time zone DEFAULT now() NOT NULL);

CREATE TABLE public.store_delivery_area_configuration_events (id uuid DEFAULT gen_random_uuid() NOT NULL, store_id uuid, delivery_area_fee_id uuid, event_type text NOT NULL, actor_user_id uuid, actor_role text NOT NULL, reason text, details jsonb DEFAULT '{}'::jsonb NOT NULL, created_at timestamp with time zone DEFAULT now() NOT NULL);

CREATE TABLE public.store_delivery_area_exclusions (id uuid DEFAULT gen_random_uuid() NOT NULL, store_id uuid NOT NULL, delivery_area_fee_id uuid NOT NULL, reason text NOT NULL, created_by uuid NOT NULL, created_at timestamp with time zone DEFAULT now() NOT NULL, updated_at timestamp with time zone DEFAULT now() NOT NULL);

CREATE TABLE public.store_hours (id uuid DEFAULT gen_random_uuid() NOT NULL, store_id uuid NOT NULL, weekday smallint NOT NULL, opens_at time without time zone, closes_at time without time zone, is_closed boolean DEFAULT false NOT NULL);

CREATE TABLE public.store_service_area_events (id uuid DEFAULT gen_random_uuid() NOT NULL, store_service_area_id uuid NOT NULL, store_id uuid NOT NULL, delivery_area_fee_id uuid NOT NULL, event_type text NOT NULL, previous_status text, new_status text NOT NULL, actor_user_id uuid, actor_role text NOT NULL, reason text, created_at timestamp with time zone DEFAULT now() NOT NULL);

CREATE TABLE public.store_service_areas (id uuid DEFAULT gen_random_uuid() NOT NULL, store_id uuid NOT NULL, delivery_area_fee_id uuid NOT NULL, status text DEFAULT 'pending_approval'::text NOT NULL, is_primary boolean DEFAULT false NOT NULL, requested_by uuid, requested_at timestamp with time zone DEFAULT now() NOT NULL, reviewed_by uuid, reviewed_at timestamp with time zone, review_note text, suspended_by uuid, suspended_at timestamp with time zone, created_at timestamp with time zone DEFAULT now() NOT NULL, updated_at timestamp with time zone DEFAULT now() NOT NULL);

CREATE TABLE public.stores (id uuid DEFAULT gen_random_uuid() NOT NULL, merchant_id uuid NOT NULL, service_area_id uuid, name text NOT NULL, slug text NOT NULL, description text, category text NOT NULL, address text NOT NULL, latitude numeric(10,7), longitude numeric(10,7), phone text, is_open boolean DEFAULT false NOT NULL, is_published boolean DEFAULT false NOT NULL, created_at timestamp with time zone DEFAULT now() NOT NULL, delivery_area text, delivery_area_key text, publication_review_status text DEFAULT 'pending'::text NOT NULL, publication_review_notes text, publication_reviewed_by uuid, publication_reviewed_at timestamp with time zone, delivery_fee_cents integer DEFAULT 0 NOT NULL, delivery_radius_km integer DEFAULT 10 NOT NULL);

CREATE TABLE public.users (id uuid NOT NULL, email text, phone text, full_name text NOT NULL, role account_role DEFAULT 'customer'::account_role NOT NULL, is_active boolean DEFAULT true NOT NULL, created_at timestamp with time zone DEFAULT now() NOT NULL, suspended_at timestamp with time zone, suspension_reason text);

ALTER TABLE public.commissions ADD CONSTRAINT commissions_pkey PRIMARY KEY (id);

ALTER TABLE public.customer_addresses ADD CONSTRAINT customer_addresses_pkey PRIMARY KEY (id);

ALTER TABLE public.customer_profiles ADD CONSTRAINT customer_profiles_pkey PRIMARY KEY (user_id);

ALTER TABLE public.deliveries ADD CONSTRAINT deliveries_pkey PRIMARY KEY (id);

ALTER TABLE public.delivery_area_admin_notification_reads ADD CONSTRAINT delivery_area_admin_notification_reads_pkey PRIMARY KEY (notification_id, admin_user_id);

ALTER TABLE public.delivery_area_admin_notifications ADD CONSTRAINT delivery_area_admin_notifications_pkey PRIMARY KEY (id);

ALTER TABLE public.delivery_area_aliases ADD CONSTRAINT delivery_area_aliases_pkey PRIMARY KEY (id);

ALTER TABLE public.delivery_area_fees ADD CONSTRAINT delivery_area_fees_pkey PRIMARY KEY (id);

ALTER TABLE public.driver_applications ADD CONSTRAINT driver_applications_pkey PRIMARY KEY (id);

ALTER TABLE public.driver_documents ADD CONSTRAINT driver_documents_pkey PRIMARY KEY (id);

ALTER TABLE public.driver_earnings ADD CONSTRAINT driver_earnings_pkey PRIMARY KEY (id);

ALTER TABLE public.drivers ADD CONSTRAINT drivers_pkey PRIMARY KEY (id);

ALTER TABLE public.eft_bank_settings ADD CONSTRAINT eft_bank_settings_pkey PRIMARY KEY (singleton);

ALTER TABLE public.merchant_applications ADD CONSTRAINT merchant_applications_pkey PRIMARY KEY (id);

ALTER TABLE public.merchant_notifications ADD CONSTRAINT merchant_notifications_pkey PRIMARY KEY (id);

ALTER TABLE public.merchant_payout_items ADD CONSTRAINT merchant_payout_items_pkey PRIMARY KEY (id);

ALTER TABLE public.merchant_payouts ADD CONSTRAINT merchant_payouts_pkey PRIMARY KEY (id);

ALTER TABLE public.merchants ADD CONSTRAINT merchants_pkey PRIMARY KEY (id);

ALTER TABLE public.order_events ADD CONSTRAINT order_events_pkey PRIMARY KEY (id);

ALTER TABLE public.order_financial_ledger ADD CONSTRAINT order_financial_ledger_pkey PRIMARY KEY (id);

ALTER TABLE public.order_items ADD CONSTRAINT order_items_pkey PRIMARY KEY (id);

ALTER TABLE public.order_refunds ADD CONSTRAINT order_refunds_pkey PRIMARY KEY (id);

ALTER TABLE public.orders ADD CONSTRAINT orders_pkey PRIMARY KEY (id);

ALTER TABLE public.payments ADD CONSTRAINT payments_pkey PRIMARY KEY (id);

ALTER TABLE public.payouts ADD CONSTRAINT payouts_pkey PRIMARY KEY (id);

ALTER TABLE public.platform_financial_settings ADD CONSTRAINT platform_financial_settings_pkey PRIMARY KEY (singleton);

ALTER TABLE public.product_categories ADD CONSTRAINT product_categories_pkey PRIMARY KEY (id);

ALTER TABLE public.product_options ADD CONSTRAINT product_options_pkey PRIMARY KEY (id);

ALTER TABLE public.products ADD CONSTRAINT products_pkey PRIMARY KEY (id);

ALTER TABLE public.service_areas ADD CONSTRAINT service_areas_pkey PRIMARY KEY (id);

ALTER TABLE public.staff_account_status_events ADD CONSTRAINT staff_account_status_events_pkey PRIMARY KEY (id);

ALTER TABLE public.store_delivery_area_configuration_events ADD CONSTRAINT store_delivery_area_configuration_events_pkey PRIMARY KEY (id);

ALTER TABLE public.store_delivery_area_exclusions ADD CONSTRAINT store_delivery_area_exclusions_pkey PRIMARY KEY (id);

ALTER TABLE public.store_hours ADD CONSTRAINT store_hours_pkey PRIMARY KEY (id);

ALTER TABLE public.store_service_area_events ADD CONSTRAINT store_service_area_events_pkey PRIMARY KEY (id);

ALTER TABLE public.store_service_areas ADD CONSTRAINT store_service_areas_pkey PRIMARY KEY (id);

ALTER TABLE public.stores ADD CONSTRAINT stores_pkey PRIMARY KEY (id);

ALTER TABLE public.users ADD CONSTRAINT users_pkey PRIMARY KEY (id);

ALTER TABLE public.deliveries ADD CONSTRAINT deliveries_order_id_key UNIQUE (order_id);

ALTER TABLE public.delivery_area_aliases ADD CONSTRAINT delivery_area_aliases_alias_key_unique UNIQUE (alias_key);

ALTER TABLE public.delivery_area_fees ADD CONSTRAINT delivery_area_fees_area_key_unique UNIQUE (area_key);

ALTER TABLE public.driver_applications ADD CONSTRAINT driver_applications_user_id_key UNIQUE (user_id);

ALTER TABLE public.driver_documents ADD CONSTRAINT driver_documents_storage_object_path_key UNIQUE (storage_object_path);

ALTER TABLE public.driver_earnings ADD CONSTRAINT driver_earnings_order_id_key UNIQUE (order_id);

ALTER TABLE public.drivers ADD CONSTRAINT drivers_user_id_key UNIQUE (user_id);

ALTER TABLE public.merchant_payout_items ADD CONSTRAINT merchant_payout_items_order_id_key UNIQUE (order_id);

ALTER TABLE public.order_financial_ledger ADD CONSTRAINT order_financial_ledger_order_id_key UNIQUE (order_id);

ALTER TABLE public.order_refunds ADD CONSTRAINT order_refunds_order_id_key UNIQUE (order_id);

ALTER TABLE public.order_refunds ADD CONSTRAINT order_refunds_payment_id_key UNIQUE (payment_id);

ALTER TABLE public.orders ADD CONSTRAINT orders_order_number_key UNIQUE (order_number);

ALTER TABLE public.payments ADD CONSTRAINT payments_provider_reference_key UNIQUE (provider_reference);

ALTER TABLE public.product_categories ADD CONSTRAINT product_categories_slug_key UNIQUE (slug);

ALTER TABLE public.products ADD CONSTRAINT products_store_id_sku_key UNIQUE (store_id, sku);

ALTER TABLE public.store_delivery_area_exclusions ADD CONSTRAINT store_delivery_area_exclusion_store_id_delivery_area_fee_id_key UNIQUE (store_id, delivery_area_fee_id);

ALTER TABLE public.store_hours ADD CONSTRAINT store_hours_store_id_weekday_key UNIQUE (store_id, weekday);

ALTER TABLE public.store_service_areas ADD CONSTRAINT store_service_areas_store_area_unique UNIQUE (store_id, delivery_area_fee_id);

ALTER TABLE public.stores ADD CONSTRAINT stores_slug_key UNIQUE (slug);

ALTER TABLE public.users ADD CONSTRAINT users_email_key UNIQUE (email);

ALTER TABLE public.users ADD CONSTRAINT users_phone_key UNIQUE (phone);

ALTER TABLE public.commissions ADD CONSTRAINT commissions_amount_cents_check CHECK (amount_cents >= 0);

ALTER TABLE public.commissions ADD CONSTRAINT commissions_rate_basis_points_check CHECK (rate_basis_points >= 0 AND rate_basis_points <= 10000);

ALTER TABLE public.customer_profiles ADD CONSTRAINT customer_profiles_address_length CHECK (address_line IS NULL OR length(TRIM(BOTH FROM address_line)) >= 5 AND length(TRIM(BOTH FROM address_line)) <= 300);

ALTER TABLE public.customer_profiles ADD CONSTRAINT customer_profiles_area_length CHECK (delivery_area IS NULL OR length(TRIM(BOTH FROM delivery_area)) >= 2 AND length(TRIM(BOTH FROM delivery_area)) <= 120);

ALTER TABLE public.customer_profiles ADD CONSTRAINT customer_profiles_full_name_length CHECK (length(TRIM(BOTH FROM full_name)) >= 2 AND length(TRIM(BOTH FROM full_name)) <= 120);

ALTER TABLE public.customer_profiles ADD CONSTRAINT customer_profiles_gate_length CHECK (gate_number IS NULL OR length(TRIM(BOTH FROM gate_number)) <= 80);

ALTER TABLE public.customer_profiles ADD CONSTRAINT customer_profiles_phone_length CHECK (length(TRIM(BOTH FROM phone)) >= 7 AND length(TRIM(BOTH FROM phone)) <= 30);

ALTER TABLE public.delivery_area_aliases ADD CONSTRAINT delivery_area_aliases_alias_name_check CHECK (length(TRIM(BOTH FROM alias_name)) >= 2 AND length(TRIM(BOTH FROM alias_name)) <= 120);

ALTER TABLE public.delivery_area_fees ADD CONSTRAINT delivery_area_fees_centre_coordinates_pair CHECK (centre_latitude IS NULL AND centre_longitude IS NULL OR centre_latitude IS NOT NULL AND centre_longitude IS NOT NULL AND centre_latitude >= '-90'::integer::numeric AND centre_latitude <= 90::numeric AND centre_longitude >= '-180'::integer::numeric AND centre_longitude <= 180::numeric);

ALTER TABLE public.delivery_area_fees ADD CONSTRAINT delivery_area_fees_fee_cents_check CHECK (fee_cents >= 0);

ALTER TABLE public.driver_applications ADD CONSTRAINT driver_applications_application_status_check CHECK (application_status = ANY (ARRAY['pending'::text, 'under_review'::text, 'approved'::text, 'rejected'::text, 'withdrawn'::text]));

ALTER TABLE public.driver_documents ADD CONSTRAINT driver_documents_document_type_check CHECK (document_type = ANY (ARRAY['identity_document'::text, 'drivers_licence'::text, 'vehicle_registration'::text, 'proof_of_address'::text, 'other'::text]));

ALTER TABLE public.driver_documents ADD CONSTRAINT driver_documents_review_status_check CHECK (review_status = ANY (ARRAY['pending'::text, 'accepted'::text, 'rejected'::text]));

ALTER TABLE public.driver_earnings ADD CONSTRAINT driver_earnings_amount_cents_check CHECK (amount_cents >= 0);

ALTER TABLE public.driver_earnings ADD CONSTRAINT driver_earnings_check CHECK (status = 'paid'::text AND paid_at IS NOT NULL AND payout_reference IS NOT NULL OR status = 'outstanding'::text AND paid_at IS NULL AND payout_reference IS NULL);

ALTER TABLE public.driver_earnings ADD CONSTRAINT driver_earnings_status_check CHECK (status = ANY (ARRAY['outstanding'::text, 'paid'::text]));

ALTER TABLE public.eft_bank_settings ADD CONSTRAINT eft_bank_settings_singleton_check CHECK (singleton);

ALTER TABLE public.merchant_applications ADD CONSTRAINT merchant_applications_application_status_check CHECK (application_status = ANY (ARRAY['pending'::text, 'under_review'::text, 'approved'::text, 'rejected'::text]));

ALTER TABLE public.merchant_applications ADD CONSTRAINT merchant_applications_area_check CHECK (length(TRIM(BOTH FROM area)) >= 2 AND length(TRIM(BOTH FROM area)) <= 120);

ALTER TABLE public.merchant_applications ADD CONSTRAINT merchant_applications_business_name_check CHECK (length(TRIM(BOTH FROM business_name)) >= 2 AND length(TRIM(BOTH FROM business_name)) <= 120);

ALTER TABLE public.merchant_applications ADD CONSTRAINT merchant_applications_check CHECK (registration_status = 'registered'::text AND NULLIF(TRIM(BOTH FROM registration_number), ''::text) IS NOT NULL OR registration_status <> 'registered'::text);

ALTER TABLE public.merchant_applications ADD CONSTRAINT merchant_applications_contact_person_check CHECK (length(TRIM(BOTH FROM contact_person)) >= 2 AND length(TRIM(BOTH FROM contact_person)) <= 120);

ALTER TABLE public.merchant_applications ADD CONSTRAINT merchant_applications_contact_phone_check CHECK (length(TRIM(BOTH FROM contact_phone)) >= 7 AND length(TRIM(BOTH FROM contact_phone)) <= 30);

ALTER TABLE public.merchant_applications ADD CONSTRAINT merchant_applications_food_category_check CHECK (food_category = ANY (ARRAY['burgers_fast_food'::text, 'pizza'::text, 'chicken'::text, 'traditional_meals'::text, 'kota_local'::text, 'drinks_desserts'::text, 'bakery'::text, 'other'::text]));

ALTER TABLE public.merchant_applications ADD CONSTRAINT merchant_applications_merchant_type_check CHECK (merchant_type = ANY (ARRAY['restaurant'::text, 'takeaway'::text, 'home_based'::text]));

ALTER TABLE public.merchant_applications ADD CONSTRAINT merchant_applications_registration_status_check CHECK (registration_status = ANY (ARRAY['registered'::text, 'sole_proprietor'::text, 'not_registered'::text, 'in_process'::text]));

ALTER TABLE public.merchant_applications ADD CONSTRAINT merchant_applications_street_address_check CHECK (length(TRIM(BOTH FROM street_address)) >= 5 AND length(TRIM(BOTH FROM street_address)) <= 300);

ALTER TABLE public.merchant_payout_items ADD CONSTRAINT merchant_payout_items_amount_cents_check CHECK (amount_cents >= 0);

ALTER TABLE public.merchant_payouts ADD CONSTRAINT merchant_payouts_amount_cents_check CHECK (amount_cents >= 0);

ALTER TABLE public.merchant_payouts ADD CONSTRAINT merchant_payouts_order_count_check CHECK (order_count >= 0);

ALTER TABLE public.merchants ADD CONSTRAINT merchants_merchant_type_check CHECK (merchant_type = ANY (ARRAY['restaurant'::text, 'takeaway'::text, 'home_based'::text]));

ALTER TABLE public.order_financial_ledger ADD CONSTRAINT order_financial_ledger_delivery_fee_cents_check CHECK (delivery_fee_cents >= 0);

ALTER TABLE public.order_financial_ledger ADD CONSTRAINT order_financial_ledger_driver_earning_cents_check CHECK (driver_earning_cents >= 0);

ALTER TABLE public.order_financial_ledger ADD CONSTRAINT order_financial_ledger_driver_payout_state_check CHECK (driver_payout_state = ANY (ARRAY['not_due'::text, 'outstanding'::text, 'paid'::text, 'needs_review'::text]));

ALTER TABLE public.order_financial_ledger ADD CONSTRAINT order_financial_ledger_food_subtotal_cents_check CHECK (food_subtotal_cents >= 0);

ALTER TABLE public.order_financial_ledger ADD CONSTRAINT order_financial_ledger_fulfilment_state_check CHECK (fulfilment_state = ANY (ARRAY['awaiting_fulfilment'::text, 'completed'::text, 'cancelled'::text, 'failed'::text]));

ALTER TABLE public.order_financial_ledger ADD CONSTRAINT order_financial_ledger_payment_state_check CHECK (payment_state = ANY (ARRAY['not_integrated'::text, 'pending'::text, 'paid'::text, 'failed'::text, 'refunded'::text, 'partially_refunded'::text]));

ALTER TABLE public.order_financial_ledger ADD CONSTRAINT order_financial_ledger_service_fee_cents_check CHECK (service_fee_cents >= 0);

ALTER TABLE public.order_items ADD CONSTRAINT order_items_line_total_cents_check CHECK (line_total_cents >= 0);

ALTER TABLE public.order_items ADD CONSTRAINT order_items_quantity_check CHECK (quantity > 0);

ALTER TABLE public.order_items ADD CONSTRAINT order_items_unit_price_cents_check CHECK (unit_price_cents >= 0);

ALTER TABLE public.order_refunds ADD CONSTRAINT order_refunds_amount_positive CHECK (amount_cents > 0);

ALTER TABLE public.order_refunds ADD CONSTRAINT order_refunds_lifecycle_check CHECK (status = 'pending'::text AND approved_at IS NULL AND approved_by IS NULL AND refunded_at IS NULL AND bank_transfer_reference IS NULL AND recorded_by IS NULL OR status = 'approved'::text AND approved_at IS NOT NULL AND approved_by IS NOT NULL AND refunded_at IS NULL AND bank_transfer_reference IS NULL AND recorded_by IS NULL OR status = 'refunded'::text AND approved_at IS NOT NULL AND approved_by IS NOT NULL AND refunded_at IS NOT NULL AND bank_transfer_reference IS NOT NULL AND recorded_by IS NOT NULL);

ALTER TABLE public.order_refunds ADD CONSTRAINT order_refunds_status_check CHECK (status = ANY (ARRAY['pending'::text, 'approved'::text, 'refunded'::text]));

ALTER TABLE public.orders ADD CONSTRAINT orders_delivery_fee_cents_check CHECK (delivery_fee_cents >= 0);

ALTER TABLE public.orders ADD CONSTRAINT orders_delivery_pin_attempts_check CHECK (delivery_pin_attempts >= 0);

ALTER TABLE public.orders ADD CONSTRAINT orders_discount_cents_check CHECK (discount_cents >= 0);

ALTER TABLE public.orders ADD CONSTRAINT orders_payment_method_check CHECK (payment_method = ANY (ARRAY['legacy'::text, 'eft_manual'::text]));

ALTER TABLE public.orders ADD CONSTRAINT orders_service_fee_cents_check CHECK (service_fee_cents >= 0);

ALTER TABLE public.orders ADD CONSTRAINT orders_subtotal_cents_check CHECK (subtotal_cents >= 0);

ALTER TABLE public.orders ADD CONSTRAINT orders_total_cents_check CHECK (total_cents >= 0);

ALTER TABLE public.payments ADD CONSTRAINT payments_amount_cents_check CHECK (amount_cents >= 0);

ALTER TABLE public.payouts ADD CONSTRAINT payouts_amount_cents_check CHECK (amount_cents >= 0);

ALTER TABLE public.payouts ADD CONSTRAINT payouts_check CHECK (((merchant_id IS NOT NULL)::integer + (driver_id IS NOT NULL)::integer) = 1);

ALTER TABLE public.platform_financial_settings ADD CONSTRAINT platform_financial_settings_driver_earning_cents_check CHECK (driver_earning_cents >= 0 AND driver_earning_cents <= 100000);

ALTER TABLE public.platform_financial_settings ADD CONSTRAINT platform_financial_settings_service_fee_basis_points_check CHECK (service_fee_basis_points >= 0 AND service_fee_basis_points <= 10000);

ALTER TABLE public.platform_financial_settings ADD CONSTRAINT platform_financial_settings_singleton_check CHECK (singleton);

ALTER TABLE public.products ADD CONSTRAINT products_price_cents_check CHECK (price_cents >= 0);

ALTER TABLE public.products ADD CONSTRAINT products_stock_quantity_check CHECK (stock_quantity IS NULL OR stock_quantity >= 0);

ALTER TABLE public.store_delivery_area_configuration_events ADD CONSTRAINT store_delivery_area_configuration_events_actor_role_check CHECK (actor_role = ANY (ARRAY['merchant'::text, 'admin'::text, 'system'::text]));

ALTER TABLE public.store_delivery_area_configuration_events ADD CONSTRAINT store_delivery_area_configuration_events_event_type_check CHECK (event_type = ANY (ARRAY['store_location_updated'::text, 'radius_updated'::text, 'area_centre_updated'::text, 'area_excluded'::text, 'area_exclusion_removed'::text]));

ALTER TABLE public.store_delivery_area_exclusions ADD CONSTRAINT store_delivery_area_exclusions_reason_check CHECK (length(TRIM(BOTH FROM reason)) >= 3 AND length(TRIM(BOTH FROM reason)) <= 500);

ALTER TABLE public.store_hours ADD CONSTRAINT store_hours_weekday_check CHECK (weekday >= 0 AND weekday <= 6);

ALTER TABLE public.store_service_area_events ADD CONSTRAINT store_service_area_events_actor_role_check CHECK (actor_role = ANY (ARRAY['merchant'::text, 'admin'::text, 'system'::text]));

ALTER TABLE public.store_service_area_events ADD CONSTRAINT store_service_area_events_event_type_check CHECK (event_type = ANY (ARRAY['requested'::text, 'approved'::text, 'rejected'::text, 'owner_suspended'::text, 'removal_confirmed'::text, 'restored_by_admin'::text, 'restricted_by_admin'::text, 're_requested'::text]));

ALTER TABLE public.store_service_areas ADD CONSTRAINT store_service_areas_status_check CHECK (status = ANY (ARRAY['pending_approval'::text, 'active'::text, 'suspended_pending_review'::text, 'rejected'::text, 'removed'::text, 'restricted_by_admin'::text]));

ALTER TABLE public.stores ADD CONSTRAINT stores_delivery_fee_cents_check CHECK (delivery_fee_cents >= 0);

ALTER TABLE public.stores ADD CONSTRAINT stores_delivery_radius_km_range CHECK (delivery_radius_km >= 1 AND delivery_radius_km <= 100);

ALTER TABLE public.stores ADD CONSTRAINT stores_publication_review_status_check CHECK (publication_review_status = ANY (ARRAY['pending'::text, 'approved'::text, 'changes_requested'::text]));

ALTER TABLE public.commissions ADD CONSTRAINT commissions_merchant_id_fkey FOREIGN KEY (merchant_id) REFERENCES merchants(id);

ALTER TABLE public.commissions ADD CONSTRAINT commissions_order_id_fkey FOREIGN KEY (order_id) REFERENCES orders(id);

ALTER TABLE public.customer_addresses ADD CONSTRAINT customer_addresses_user_id_fkey FOREIGN KEY (user_id) REFERENCES users(id);

ALTER TABLE public.customer_profiles ADD CONSTRAINT customer_profiles_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;

ALTER TABLE public.deliveries ADD CONSTRAINT deliveries_driver_id_fkey FOREIGN KEY (driver_id) REFERENCES drivers(id);

ALTER TABLE public.deliveries ADD CONSTRAINT deliveries_order_id_fkey FOREIGN KEY (order_id) REFERENCES orders(id);

ALTER TABLE public.delivery_area_admin_notification_reads ADD CONSTRAINT delivery_area_admin_notification_reads_admin_user_id_fkey FOREIGN KEY (admin_user_id) REFERENCES auth.users(id) ON DELETE CASCADE;

ALTER TABLE public.delivery_area_admin_notification_reads ADD CONSTRAINT delivery_area_admin_notification_reads_notification_id_fkey FOREIGN KEY (notification_id) REFERENCES delivery_area_admin_notifications(id) ON DELETE CASCADE;

ALTER TABLE public.delivery_area_admin_notifications ADD CONSTRAINT delivery_area_admin_notifications_store_id_fkey FOREIGN KEY (store_id) REFERENCES stores(id) ON DELETE CASCADE;

ALTER TABLE public.delivery_area_aliases ADD CONSTRAINT delivery_area_aliases_created_by_fkey FOREIGN KEY (created_by) REFERENCES auth.users(id);

ALTER TABLE public.delivery_area_aliases ADD CONSTRAINT delivery_area_aliases_delivery_area_fee_id_fkey FOREIGN KEY (delivery_area_fee_id) REFERENCES delivery_area_fees(id) ON DELETE CASCADE;

ALTER TABLE public.delivery_area_fees ADD CONSTRAINT delivery_area_fees_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES auth.users(id);

ALTER TABLE public.driver_applications ADD CONSTRAINT driver_applications_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES users(id);

ALTER TABLE public.driver_applications ADD CONSTRAINT driver_applications_service_area_id_fkey FOREIGN KEY (service_area_id) REFERENCES service_areas(id);

ALTER TABLE public.driver_applications ADD CONSTRAINT driver_applications_user_id_fkey FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE;

ALTER TABLE public.driver_documents ADD CONSTRAINT driver_documents_application_id_fkey FOREIGN KEY (application_id) REFERENCES driver_applications(id) ON DELETE CASCADE;

ALTER TABLE public.driver_documents ADD CONSTRAINT driver_documents_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES users(id);

ALTER TABLE public.driver_earnings ADD CONSTRAINT driver_earnings_driver_id_fkey FOREIGN KEY (driver_id) REFERENCES drivers(id);

ALTER TABLE public.driver_earnings ADD CONSTRAINT driver_earnings_order_id_fkey FOREIGN KEY (order_id) REFERENCES orders(id) ON DELETE RESTRICT;

ALTER TABLE public.drivers ADD CONSTRAINT drivers_user_id_fkey FOREIGN KEY (user_id) REFERENCES users(id);

ALTER TABLE public.eft_bank_settings ADD CONSTRAINT eft_bank_settings_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES users(id);

ALTER TABLE public.merchant_applications ADD CONSTRAINT merchant_applications_merchant_id_fkey FOREIGN KEY (merchant_id) REFERENCES merchants(id);

ALTER TABLE public.merchant_applications ADD CONSTRAINT merchant_applications_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES users(id);

ALTER TABLE public.merchant_applications ADD CONSTRAINT merchant_applications_store_id_fkey FOREIGN KEY (store_id) REFERENCES stores(id);

ALTER TABLE public.merchant_applications ADD CONSTRAINT merchant_applications_user_id_fkey FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE;

ALTER TABLE public.merchant_notifications ADD CONSTRAINT merchant_notifications_recipient_user_id_fkey FOREIGN KEY (recipient_user_id) REFERENCES auth.users(id) ON DELETE CASCADE;

ALTER TABLE public.merchant_notifications ADD CONSTRAINT merchant_notifications_store_id_fkey FOREIGN KEY (store_id) REFERENCES stores(id) ON DELETE CASCADE;

ALTER TABLE public.merchant_payout_items ADD CONSTRAINT merchant_payout_items_order_id_fkey FOREIGN KEY (order_id) REFERENCES order_financial_ledger(order_id) ON DELETE RESTRICT;

ALTER TABLE public.merchant_payout_items ADD CONSTRAINT merchant_payout_items_payout_id_fkey FOREIGN KEY (payout_id) REFERENCES merchant_payouts(id) ON DELETE RESTRICT;

ALTER TABLE public.merchant_payouts ADD CONSTRAINT merchant_payouts_created_by_fkey FOREIGN KEY (created_by) REFERENCES auth.users(id);

ALTER TABLE public.merchant_payouts ADD CONSTRAINT merchant_payouts_merchant_id_fkey FOREIGN KEY (merchant_id) REFERENCES merchants(id);

ALTER TABLE public.merchants ADD CONSTRAINT merchants_owner_user_id_fkey FOREIGN KEY (owner_user_id) REFERENCES users(id);

ALTER TABLE public.order_events ADD CONSTRAINT order_events_actor_user_id_fkey FOREIGN KEY (actor_user_id) REFERENCES users(id);

ALTER TABLE public.order_events ADD CONSTRAINT order_events_order_id_fkey FOREIGN KEY (order_id) REFERENCES orders(id);

ALTER TABLE public.order_financial_ledger ADD CONSTRAINT order_financial_ledger_merchant_id_fkey FOREIGN KEY (merchant_id) REFERENCES merchants(id);

ALTER TABLE public.order_financial_ledger ADD CONSTRAINT order_financial_ledger_order_id_fkey FOREIGN KEY (order_id) REFERENCES orders(id) ON DELETE RESTRICT;

ALTER TABLE public.order_items ADD CONSTRAINT order_items_order_id_fkey FOREIGN KEY (order_id) REFERENCES orders(id) ON DELETE CASCADE;

ALTER TABLE public.order_items ADD CONSTRAINT order_items_product_id_fkey FOREIGN KEY (product_id) REFERENCES products(id);

ALTER TABLE public.order_refunds ADD CONSTRAINT order_refunds_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES users(id);

ALTER TABLE public.order_refunds ADD CONSTRAINT order_refunds_order_id_fkey FOREIGN KEY (order_id) REFERENCES orders(id) ON DELETE RESTRICT;

ALTER TABLE public.order_refunds ADD CONSTRAINT order_refunds_payment_id_fkey FOREIGN KEY (payment_id) REFERENCES payments(id) ON DELETE RESTRICT;

ALTER TABLE public.order_refunds ADD CONSTRAINT order_refunds_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES users(id);

ALTER TABLE public.orders ADD CONSTRAINT orders_address_id_fkey FOREIGN KEY (address_id) REFERENCES customer_addresses(id);

ALTER TABLE public.orders ADD CONSTRAINT orders_customer_id_fkey FOREIGN KEY (customer_id) REFERENCES users(id);

ALTER TABLE public.orders ADD CONSTRAINT orders_store_id_fkey FOREIGN KEY (store_id) REFERENCES stores(id);

ALTER TABLE public.payments ADD CONSTRAINT payments_order_id_fkey FOREIGN KEY (order_id) REFERENCES orders(id);

ALTER TABLE public.payments ADD CONSTRAINT payments_verified_by_fkey FOREIGN KEY (verified_by) REFERENCES users(id);

ALTER TABLE public.payouts ADD CONSTRAINT payouts_driver_id_fkey FOREIGN KEY (driver_id) REFERENCES drivers(id);

ALTER TABLE public.payouts ADD CONSTRAINT payouts_merchant_id_fkey FOREIGN KEY (merchant_id) REFERENCES merchants(id);

ALTER TABLE public.platform_financial_settings ADD CONSTRAINT platform_financial_settings_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES auth.users(id);

ALTER TABLE public.product_categories ADD CONSTRAINT product_categories_parent_id_fkey FOREIGN KEY (parent_id) REFERENCES product_categories(id);

ALTER TABLE public.product_options ADD CONSTRAINT product_options_product_id_fkey FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE CASCADE;

ALTER TABLE public.products ADD CONSTRAINT products_category_id_fkey FOREIGN KEY (category_id) REFERENCES product_categories(id);

ALTER TABLE public.products ADD CONSTRAINT products_store_id_fkey FOREIGN KEY (store_id) REFERENCES stores(id);

ALTER TABLE public.staff_account_status_events ADD CONSTRAINT staff_account_status_events_changed_by_fkey FOREIGN KEY (changed_by) REFERENCES users(id);

ALTER TABLE public.staff_account_status_events ADD CONSTRAINT staff_account_status_events_staff_user_id_fkey FOREIGN KEY (staff_user_id) REFERENCES users(id);

ALTER TABLE public.store_delivery_area_configuration_events ADD CONSTRAINT store_delivery_area_configuration_eve_delivery_area_fee_id_fkey FOREIGN KEY (delivery_area_fee_id) REFERENCES delivery_area_fees(id) ON DELETE SET NULL;

ALTER TABLE public.store_delivery_area_configuration_events ADD CONSTRAINT store_delivery_area_configuration_events_actor_user_id_fkey FOREIGN KEY (actor_user_id) REFERENCES auth.users(id);

ALTER TABLE public.store_delivery_area_configuration_events ADD CONSTRAINT store_delivery_area_configuration_events_store_id_fkey FOREIGN KEY (store_id) REFERENCES stores(id) ON DELETE SET NULL;

ALTER TABLE public.store_delivery_area_exclusions ADD CONSTRAINT store_delivery_area_exclusions_created_by_fkey FOREIGN KEY (created_by) REFERENCES auth.users(id);

ALTER TABLE public.store_delivery_area_exclusions ADD CONSTRAINT store_delivery_area_exclusions_delivery_area_fee_id_fkey FOREIGN KEY (delivery_area_fee_id) REFERENCES delivery_area_fees(id) ON DELETE CASCADE;

ALTER TABLE public.store_delivery_area_exclusions ADD CONSTRAINT store_delivery_area_exclusions_store_id_fkey FOREIGN KEY (store_id) REFERENCES stores(id) ON DELETE CASCADE;

ALTER TABLE public.store_hours ADD CONSTRAINT store_hours_store_id_fkey FOREIGN KEY (store_id) REFERENCES stores(id) ON DELETE CASCADE;

ALTER TABLE public.store_service_area_events ADD CONSTRAINT store_service_area_events_actor_user_id_fkey FOREIGN KEY (actor_user_id) REFERENCES auth.users(id);

ALTER TABLE public.store_service_area_events ADD CONSTRAINT store_service_area_events_delivery_area_fee_id_fkey FOREIGN KEY (delivery_area_fee_id) REFERENCES delivery_area_fees(id) ON DELETE RESTRICT;

ALTER TABLE public.store_service_area_events ADD CONSTRAINT store_service_area_events_store_id_fkey FOREIGN KEY (store_id) REFERENCES stores(id) ON DELETE RESTRICT;

ALTER TABLE public.store_service_area_events ADD CONSTRAINT store_service_area_events_store_service_area_id_fkey FOREIGN KEY (store_service_area_id) REFERENCES store_service_areas(id) ON DELETE RESTRICT;

ALTER TABLE public.store_service_areas ADD CONSTRAINT store_service_areas_delivery_area_fee_id_fkey FOREIGN KEY (delivery_area_fee_id) REFERENCES delivery_area_fees(id) ON DELETE RESTRICT;

ALTER TABLE public.store_service_areas ADD CONSTRAINT store_service_areas_requested_by_fkey FOREIGN KEY (requested_by) REFERENCES auth.users(id);

ALTER TABLE public.store_service_areas ADD CONSTRAINT store_service_areas_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES auth.users(id);

ALTER TABLE public.store_service_areas ADD CONSTRAINT store_service_areas_store_id_fkey FOREIGN KEY (store_id) REFERENCES stores(id) ON DELETE CASCADE;

ALTER TABLE public.store_service_areas ADD CONSTRAINT store_service_areas_suspended_by_fkey FOREIGN KEY (suspended_by) REFERENCES auth.users(id);

ALTER TABLE public.stores ADD CONSTRAINT stores_merchant_id_fkey FOREIGN KEY (merchant_id) REFERENCES merchants(id);

ALTER TABLE public.stores ADD CONSTRAINT stores_publication_reviewed_by_fkey FOREIGN KEY (publication_reviewed_by) REFERENCES users(id);

ALTER TABLE public.stores ADD CONSTRAINT stores_service_area_id_fkey FOREIGN KEY (service_area_id) REFERENCES service_areas(id);

ALTER TABLE public.users ADD CONSTRAINT users_auth_user_id_fkey FOREIGN KEY (id) REFERENCES auth.users(id) ON DELETE CASCADE;

CREATE INDEX deliveries_driver_created_idx ON public.deliveries USING btree (driver_id, created_at DESC);

CREATE INDEX delivery_area_admin_notifications_created_idx ON public.delivery_area_admin_notifications USING btree (created_at DESC);

CREATE INDEX delivery_area_aliases_area_idx ON public.delivery_area_aliases USING btree (delivery_area_fee_id);

CREATE INDEX idx_driver_applications_status_created ON public.driver_applications USING btree (application_status, submitted_at DESC);

CREATE INDEX idx_driver_documents_application ON public.driver_documents USING btree (application_id);

CREATE INDEX driver_earnings_driver_status_created_idx ON public.driver_earnings USING btree (driver_id, status, created_at DESC);

CREATE INDEX merchant_applications_status_date ON public.merchant_applications USING btree (application_status, submitted_at DESC);

CREATE UNIQUE INDEX merchant_applications_one_open_per_user ON public.merchant_applications USING btree (user_id) WHERE (application_status = ANY (ARRAY['pending'::text, 'under_review'::text]));

CREATE INDEX merchant_notifications_recipient_created_idx ON public.merchant_notifications USING btree (recipient_user_id, created_at DESC);

CREATE INDEX merchant_payout_items_payout_idx ON public.merchant_payout_items USING btree (payout_id);

CREATE INDEX merchant_payouts_merchant_paid_idx ON public.merchant_payouts USING btree (merchant_id, paid_at DESC);

CREATE INDEX idx_order_events_order_created ON public.order_events USING btree (order_id, created_at);

CREATE INDEX order_financial_ledger_merchant_created_idx ON public.order_financial_ledger USING btree (merchant_id, created_at DESC);

CREATE INDEX order_financial_ledger_payment_state_idx ON public.order_financial_ledger USING btree (payment_state, created_at DESC);

CREATE INDEX order_financial_ledger_fulfilment_state_idx ON public.order_financial_ledger USING btree (fulfilment_state, created_at DESC);

CREATE INDEX order_refunds_status_requested_idx ON public.order_refunds USING btree (status, requested_at);

CREATE INDEX orders_dispatch_queue_idx ON public.orders USING btree (status, created_at) WHERE (status = 'ready_for_pickup'::order_status);

CREATE UNIQUE INDEX orders_guest_access_token_uidx ON public.orders USING btree (guest_access_token);

CREATE INDEX idx_orders_customer_created ON public.orders USING btree (customer_id, created_at DESC);

CREATE INDEX orders_customer_history_idx ON public.orders USING btree (customer_id, created_at DESC) WHERE (customer_id IS NOT NULL);

CREATE INDEX idx_orders_store_status ON public.orders USING btree (store_id, status);

CREATE INDEX payments_status_created_idx ON public.payments USING btree (status, created_at DESC);

CREATE INDEX idx_products_store_available ON public.products USING btree (store_id, is_available);

CREATE INDEX staff_account_status_events_user_date_idx ON public.staff_account_status_events USING btree (staff_user_id, created_at DESC);

CREATE INDEX store_delivery_area_configuration_events_store_idx ON public.store_delivery_area_configuration_events USING btree (store_id, created_at DESC);

CREATE INDEX store_delivery_area_exclusions_store_idx ON public.store_delivery_area_exclusions USING btree (store_id);

CREATE INDEX store_service_area_events_store_created_idx ON public.store_service_area_events USING btree (store_id, created_at DESC);

CREATE INDEX store_service_areas_area_status_idx ON public.store_service_areas USING btree (delivery_area_fee_id, status);

CREATE INDEX store_service_areas_store_status_idx ON public.store_service_areas USING btree (store_id, status);

CREATE UNIQUE INDEX store_service_areas_one_primary_idx ON public.store_service_areas USING btree (store_id) WHERE ((is_primary = true) AND (status = 'active'::text));

CREATE INDEX idx_stores_area_published ON public.stores USING btree (service_area_id, is_published);

CREATE INDEX idx_stores_public_delivery_area ON public.stores USING btree (delivery_area_key) WHERE (is_published = true);

CREATE OR REPLACE FUNCTION private.assigned_driver(p_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    SELECT EXISTS (
        SELECT 1
        FROM public.deliveries d
        JOIN public.drivers dr ON dr.id = d.driver_id
        WHERE d.id = p_id
          AND dr.user_id = (SELECT auth.uid())
    );
$function$;

CREATE OR REPLACE FUNCTION private.create_order_financial_ledger()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE
  v_merchant_id uuid;
BEGIN
  SELECT merchant_id INTO v_merchant_id
  FROM public.stores WHERE id=NEW.store_id;

  IF v_merchant_id IS NULL THEN
    RAISE EXCEPTION 'The merchant linked to this order could not be found.';
  END IF;

  INSERT INTO public.order_financial_ledger(
    order_id,merchant_id,food_subtotal_cents,service_fee_cents,
    delivery_fee_cents,driver_earning_cents,delivery_margin_cents
  ) VALUES (
    NEW.id,v_merchant_id,NEW.subtotal_cents,NEW.service_fee_cents,
    NEW.delivery_fee_cents,coalesce(NEW.driver_earning_cents_snapshot,0),
    NEW.delivery_fee_cents-coalesce(NEW.driver_earning_cents_snapshot,0)
  )
  ON CONFLICT(order_id) DO NOTHING;

  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION private.create_order_refund_request(p_order_id uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_payment public.payments%ROWTYPE;
  v_order public.orders%ROWTYPE;
  v_refund_amount integer;
BEGIN
  SELECT * INTO v_order
  FROM public.orders
  WHERE id=p_order_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN;
  END IF;

  -- The customer receives the food subtotal and delivery fee.
  -- The fixed Dash Express service fee is non-refundable.
  v_refund_amount := coalesce(v_order.subtotal_cents,0)
                   + coalesce(v_order.delivery_fee_cents,0);

  IF v_refund_amount <= 0 THEN
    RETURN;
  END IF;

  SELECT * INTO v_payment
  FROM public.payments
  WHERE order_id=p_order_id AND provider='manual_eft'
  FOR UPDATE;

  IF NOT FOUND OR v_payment.status<>'paid' THEN
    RETURN;
  END IF;

  INSERT INTO public.order_refunds(order_id,payment_id,amount_cents,reason)
  VALUES(
    p_order_id,
    v_payment.id,
    v_refund_amount,
    left(trim(coalesce(p_reason,'Cancellation refund. Service fee is non-refundable.')),500)
  )
  ON CONFLICT(order_id) DO NOTHING;
END;
$function$;

CREATE OR REPLACE FUNCTION private.driver_owns_order(p_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    SELECT EXISTS (
        SELECT 1
        FROM public.deliveries d
        JOIN public.drivers dr ON dr.id = d.driver_id
        WHERE d.order_id = p_id
          AND dr.user_id = (SELECT auth.uid())
    );
$function$;

CREATE OR REPLACE FUNCTION private.is_admin()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    SELECT EXISTS (
        SELECT 1
        FROM public.users u
        WHERE u.id = (SELECT auth.uid())
          AND u.role = 'admin'::public.account_role
          AND u.is_active = true
    );
$function$;

CREATE OR REPLACE FUNCTION private.is_customer_account(p_user_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.users u
    WHERE u.id = p_user_id
      AND u.role = 'customer'
  );
$function$;

CREATE OR REPLACE FUNCTION private.manages_order(p_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    SELECT EXISTS (
        SELECT 1
        FROM public.orders o
        JOIN public.stores s ON s.id = o.store_id
        JOIN public.merchants m ON m.id = s.merchant_id
        WHERE o.id = p_id
          AND m.owner_user_id = (SELECT auth.uid())
    );
$function$;

CREATE OR REPLACE FUNCTION private.owns_driver(p_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    SELECT EXISTS (
        SELECT 1
        FROM public.drivers d
        WHERE d.id = p_id
          AND d.user_id = (SELECT auth.uid())
    );
$function$;

CREATE OR REPLACE FUNCTION private.owns_merchant(p_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    SELECT EXISTS (
        SELECT 1
        FROM public.merchants m
        WHERE m.id = p_id
          AND m.owner_user_id = (SELECT auth.uid())
    );
$function$;

CREATE OR REPLACE FUNCTION private.owns_order(p_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    SELECT EXISTS (
        SELECT 1
        FROM public.orders o
        WHERE o.id = p_id
          AND o.customer_id = (SELECT auth.uid())
    );
$function$;

CREATE OR REPLACE FUNCTION private.owns_product(p_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    SELECT EXISTS (
        SELECT 1
        FROM public.products p
        JOIN public.stores s ON s.id = p.store_id
        JOIN public.merchants m ON m.id = s.merchant_id
        WHERE p.id = p_id
          AND m.owner_user_id = (SELECT auth.uid())
    );
$function$;

CREATE OR REPLACE FUNCTION private.owns_store(p_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    SELECT EXISTS (
        SELECT 1
        FROM public.stores s
        JOIN public.merchants m ON m.id = s.merchant_id
        WHERE s.id = p_id
          AND m.owner_user_id = (SELECT auth.uid())
    );
$function$;

CREATE OR REPLACE FUNCTION private.prevent_guest_order_with_registered_email()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'auth', 'pg_temp'
AS $function$
BEGIN
  IF NEW.customer_id IS NULL
     AND NULLIF(btrim(NEW.guest_email), '') IS NOT NULL
     AND EXISTS (
       SELECT 1
       FROM auth.users au
       WHERE lower(au.email) = lower(btrim(NEW.guest_email))
     )
  THEN
    RAISE EXCEPTION USING
      ERRCODE = 'P0001',
      MESSAGE = 'DASH_ACCOUNT_EMAIL_EXISTS';
  END IF;

  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION private.prevent_non_customer_order()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
BEGIN
  IF NEW.customer_id IS NOT NULL
     AND NOT private.is_customer_account(NEW.customer_id) THEN
    RAISE EXCEPTION USING
      ERRCODE = 'P0001',
      MESSAGE = 'DASH_CUSTOMER_ACCOUNT_REQUIRED';
  END IF;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION private.prevent_non_customer_profile()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
BEGIN
  IF NOT private.is_customer_account(NEW.user_id) THEN
    RAISE EXCEPTION USING
      ERRCODE = 'P0001',
      MESSAGE = 'DASH_CUSTOMER_ACCOUNT_REQUIRED';
  END IF;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION private.prevent_suspended_merchant_order_updates()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
BEGIN
  IF auth.uid() IS NOT NULL
     AND NEW.status IS DISTINCT FROM OLD.status
     AND EXISTS (
       SELECT 1
       FROM public.stores s
       JOIN public.merchants m ON m.id=s.merchant_id
       JOIN public.users u ON u.id=m.owner_user_id
       WHERE s.id=NEW.store_id
         AND m.owner_user_id=auth.uid()
         AND u.is_active=false
     ) THEN
    RAISE EXCEPTION 'This Dash Express staff account is suspended. Contact platform administration.';
  END IF;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION private.snapshot_order_financial_allocations()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE
  v_driver_earning integer;
BEGIN
  SELECT driver_earning_cents
    INTO v_driver_earning
  FROM public.platform_financial_settings
  WHERE singleton=true;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Dash Express financial settings have not been configured.';
  END IF;

  -- The customer service fee is fixed at R10.00 for every order.
  NEW.service_fee_rate_basis_points := 0;
  NEW.service_fee_cents := 1000;
  NEW.driver_earning_cents_snapshot := v_driver_earning;
  NEW.total_cents := NEW.subtotal_cents + NEW.service_fee_cents + NEW.delivery_fee_cents;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION private.update_financial_ledger_on_order_status()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE
  v_merchant_id uuid;
  v_driver_id uuid;
  v_driver_amount integer;
BEGIN
  IF NEW.status IS NOT DISTINCT FROM OLD.status THEN
    RETURN NEW;
  END IF;

  IF NEW.status='delivered' THEN
    SELECT merchant_id INTO v_merchant_id
    FROM public.stores WHERE id=NEW.store_id;

    INSERT INTO public.order_financial_ledger(
      order_id,merchant_id,food_subtotal_cents,service_fee_cents,
      delivery_fee_cents,driver_earning_cents,delivery_margin_cents,
      fulfilment_state,driver_payout_state
    ) VALUES (
      NEW.id,v_merchant_id,NEW.subtotal_cents,NEW.service_fee_cents,
      NEW.delivery_fee_cents,coalesce(NEW.driver_earning_cents_snapshot,2000),
      NEW.delivery_fee_cents-coalesce(NEW.driver_earning_cents_snapshot,2000),
      'completed','needs_review'
    )
    ON CONFLICT(order_id) DO NOTHING;

    SELECT d.driver_id INTO v_driver_id
    FROM public.deliveries d
    WHERE d.order_id=NEW.id;

    v_driver_amount := coalesce(NEW.driver_earning_cents_snapshot,2000);

    IF v_driver_id IS NOT NULL THEN
      INSERT INTO public.driver_earnings(order_id,driver_id,amount_cents)
      VALUES(NEW.id,v_driver_id,v_driver_amount)
      ON CONFLICT(order_id) DO NOTHING;

      UPDATE public.order_financial_ledger
      SET fulfilment_state='completed',
          driver_payout_state='outstanding',
          updated_at=now()
      WHERE order_id=NEW.id;
    ELSE
      UPDATE public.order_financial_ledger
      SET fulfilment_state='completed',
          driver_payout_state='needs_review',
          updated_at=now()
      WHERE order_id=NEW.id;
    END IF;

  ELSIF NEW.status='cancelled' THEN
    UPDATE public.order_financial_ledger
    SET fulfilment_state='cancelled',driver_payout_state='not_due',updated_at=now()
    WHERE order_id=NEW.id;

  ELSIF NEW.status='failed' THEN
    UPDATE public.order_financial_ledger
    SET fulfilment_state='failed',driver_payout_state='not_due',updated_at=now()
    WHERE order_id=NEW.id;
  END IF;

  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.account_type_available(p_requested_type text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
  v_role text;
BEGIN
  IF v_user_id IS NULL OR p_requested_type NOT IN ('merchant','driver') THEN
    RETURN false;
  END IF;

  SELECT role INTO v_role
  FROM public.users
  WHERE id = v_user_id;

  IF p_requested_type = 'merchant' THEN
    RETURN coalesce(v_role,'') <> 'driver'
      AND NOT EXISTS (
        SELECT 1 FROM public.driver_applications WHERE user_id = v_user_id
      );
  END IF;

  RETURN coalesce(v_role,'') <> 'merchant_owner'
    AND NOT EXISTS (
      SELECT 1 FROM public.merchant_applications WHERE user_id = v_user_id
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_approve_order_refund(p_refund_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE v_refund public.order_refunds%ROWTYPE;
BEGIN
  IF NOT private.is_admin() THEN RAISE EXCEPTION 'Administrator access required.'; END IF;

  SELECT * INTO v_refund FROM public.order_refunds
  WHERE id=p_refund_id FOR UPDATE;

  IF NOT FOUND OR v_refund.status<>'pending' THEN
    RAISE EXCEPTION 'Pending refund request not found. Refresh the list.';
  END IF;

  UPDATE public.order_refunds
  SET status='approved',approved_at=now(),approved_by=auth.uid()
  WHERE id=p_refund_id;

  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  SELECT o.id,auth.uid(),o.status,o.status,'Customer refund request approved. Refund amount: '||
    to_char(v_refund.amount_cents/100.0,'FM999999990.00')||' ZAR. Bank transfer still required.'
  FROM public.orders o WHERE o.id=v_refund.order_id;

  RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_get_delivery_area_notifications()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE v_result jsonb;
BEGIN
  IF NOT private.is_admin() THEN RAISE EXCEPTION 'Administrator access required.'; END IF;
  SELECT coalesce(jsonb_agg(row_data ORDER BY created_at DESC),'[]'::jsonb)
  INTO v_result
  FROM (
    SELECT jsonb_build_object(
      'id',n.id,'store_id',n.store_id,'type',n.notification_type,
      'title',n.title,'message',n.message,'metadata',n.metadata,
      'created_at',n.created_at,'read_at',r.read_at
    ) AS row_data,n.created_at
    FROM public.delivery_area_admin_notifications n
    LEFT JOIN public.delivery_area_admin_notification_reads r
      ON r.notification_id=n.id AND r.admin_user_id=auth.uid()
    ORDER BY n.created_at DESC LIMIT 100
  ) rows;
  RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_get_eft_bank_settings()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE v_result jsonb;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;
  SELECT jsonb_build_object(
    'account_holder',account_holder,
    'bank_name',bank_name,
    'account_number',account_number,
    'account_type',account_type,
    'branch_code',branch_code,
    'payment_instructions',payment_instructions,
    'is_configured',is_configured,
    'updated_at',updated_at
  ) INTO v_result
  FROM public.eft_bank_settings WHERE singleton=true;
  RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_get_financial_settings()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE v_result jsonb;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;

  SELECT jsonb_build_object(
    'service_fee_cents',1000,
    'driver_earning_cents',driver_earning_cents,
    'updated_at',updated_at
  )
  INTO v_result
  FROM public.platform_financial_settings
  WHERE singleton=true;

  IF v_result IS NULL THEN
    RAISE EXCEPTION 'Dash Express financial settings have not been configured.';
  END IF;

  RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_list_delivery_area_fees()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE v_result jsonb;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'id',id,
    'area_name',area_name,
    'fee_cents',fee_cents,
    'is_active',is_active,
    'centre_latitude',centre_latitude,
    'centre_longitude',centre_longitude,
    'updated_at',updated_at
  ) ORDER BY area_name),'[]'::jsonb)
  INTO v_result
  FROM public.delivery_area_fees;
  RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_list_driver_earnings(p_status text DEFAULT 'all'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE v_result jsonb;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;
  IF p_status NOT IN ('all','outstanding','paid') THEN
    RAISE EXCEPTION 'Invalid driver payout status.';
  END IF;

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'id',e.id,'order_id',e.order_id,'order_number',o.order_number,
    'driver_id',e.driver_id,'driver_name',u.full_name,
    'amount_cents',e.amount_cents,'status',e.status,
    'created_at',e.created_at,'paid_at',e.paid_at,
    'payout_reference',e.payout_reference
  ) ORDER BY e.created_at DESC),'[]'::jsonb)
  INTO v_result
  FROM public.driver_earnings e
  JOIN public.orders o ON o.id=e.order_id
  JOIN public.drivers d ON d.id=e.driver_id
  JOIN public.users u ON u.id=d.user_id
  WHERE p_status='all' OR e.status=p_status;

  RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_list_merchant_settlements()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE
  v_outstanding jsonb;
  v_history jsonb;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;

  SELECT coalesce(jsonb_agg(to_jsonb(s) ORDER BY s.total_cents DESC),'[]'::jsonb)
  INTO v_outstanding
  FROM (
    SELECT l.merchant_id,
           m.trading_name AS merchant_name,
           count(*)::integer AS orders_count,
           sum(l.food_subtotal_cents)::integer AS total_cents,
           min(l.created_at) AS first_order_at,
           max(l.created_at) AS last_order_at
    FROM public.order_financial_ledger l
    JOIN public.merchants m ON m.id=l.merchant_id
    WHERE l.fulfilment_state='completed'
      AND NOT EXISTS (
        SELECT 1 FROM public.merchant_payout_items i
        WHERE i.order_id=l.order_id
      )
    GROUP BY l.merchant_id,m.trading_name
  ) s;

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'merchant_name',m.trading_name,
    'order_number',o.order_number,
    'amount_cents',i.amount_cents,
    'payout_reference',p.payout_reference,
    'paid_at',p.paid_at,
    'payout_id',p.id
  ) ORDER BY p.paid_at DESC,o.order_number DESC),'[]'::jsonb)
  INTO v_history
  FROM public.merchant_payout_items i
  JOIN public.merchant_payouts p ON p.id=i.payout_id
  JOIN public.merchants m ON m.id=p.merchant_id
  JOIN public.orders o ON o.id=i.order_id;

  RETURN jsonb_build_object(
    'outstanding',v_outstanding,
    'history',v_history
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_list_order_financial_ledger(p_fulfilment_state text DEFAULT 'all'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE v_result jsonb;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;
  IF p_fulfilment_state NOT IN ('all','awaiting_fulfilment','completed','cancelled','failed') THEN
    RAISE EXCEPTION 'Invalid fulfilment filter.';
  END IF;

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'order_id',l.order_id,'order_number',o.order_number,
    'merchant_id',l.merchant_id,'merchant_name',m.trading_name,
    'food_subtotal_cents',l.food_subtotal_cents,
    'service_fee_cents',l.service_fee_cents,
    'delivery_fee_cents',l.delivery_fee_cents,
    'driver_earning_cents',l.driver_earning_cents,
    'delivery_margin_cents',l.delivery_margin_cents,
    'payment_provider',l.payment_provider,
    'provider_payment_reference',l.provider_payment_reference,
    'payment_state',l.payment_state,
    'fulfilment_state',l.fulfilment_state,
    'driver_payout_state',l.driver_payout_state,
    'created_at',l.created_at
  ) ORDER BY l.created_at DESC),'[]'::jsonb)
  INTO v_result
  FROM public.order_financial_ledger l
  JOIN public.orders o ON o.id=l.order_id
  JOIN public.merchants m ON m.id=l.merchant_id
  WHERE p_fulfilment_state='all' OR l.fulfilment_state=p_fulfilment_state;

  RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_list_pending_eft_payments()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE v_result jsonb;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'payment_id',p.id,
    'order_id',o.id,
    'order_number',o.order_number,
    'customer_name',coalesce(o.guest_name,'Customer'),
    'customer_phone',o.guest_phone,
    'amount_cents',p.amount_cents,
    'payment_reference',p.provider_reference,
    'created_at',p.created_at,
    'store_name',s.name
  ) ORDER BY p.created_at ASC),'[]'::jsonb)
  INTO v_result
  FROM public.payments p
  JOIN public.orders o ON o.id=p.order_id
  JOIN public.stores s ON s.id=o.store_id
  WHERE p.provider='manual_eft'
    AND p.status='pending'
    AND o.status='pending_payment';
  RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_list_pending_order_refunds()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE v_result jsonb;
BEGIN
  IF NOT private.is_admin() THEN RAISE EXCEPTION 'Administrator access required.'; END IF;

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'refund_id',r.id,
    'order_id',r.order_id,
    'order_number',o.order_number,
    'customer_name',coalesce(o.guest_name,'Customer'),
    'customer_phone',o.guest_phone,
    'store_name',s.name,
    'amount_cents',r.amount_cents,
    'reason',r.reason,
    'status',r.status,
    'requested_at',r.requested_at,
    'approved_at',r.approved_at,
    'payment_reference',p.provider_reference
  ) ORDER BY CASE r.status WHEN 'pending' THEN 0 ELSE 1 END,r.requested_at),'[]'::jsonb)
  INTO v_result
  FROM public.order_refunds r
  JOIN public.orders o ON o.id=r.order_id
  JOIN public.stores s ON s.id=o.store_id
  JOIN public.payments p ON p.id=r.payment_id
  WHERE r.status IN ('pending','approved');

  RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_list_staff_accounts()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'private', 'auth', 'pg_temp'
AS $function$
DECLARE v_result jsonb;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;

  SELECT coalesce(jsonb_agg(row_data ORDER BY created_at DESC), '[]'::jsonb)
  INTO v_result
  FROM (
    SELECT
      u.created_at,
      jsonb_build_object(
        'user_id',u.id,
        'email',a.email,
        'full_name',u.full_name,
        'role',u.role::text,
        'is_active',u.is_active,
        'created_at',u.created_at,
        'suspended_at',u.suspended_at,
        'suspension_reason',u.suspension_reason,
        'business_name',m.trading_name,
        'store_name',s.name,
        'driver_status',d.verification_status,
        'driver_available',coalesce(d.is_available,false)
      ) AS row_data
    FROM public.users u
    JOIN auth.users a ON a.id=u.id
    LEFT JOIN public.merchants m ON m.owner_user_id=u.id
    LEFT JOIN public.stores s ON s.merchant_id=m.id
    LEFT JOIN public.drivers d ON d.user_id=u.id
    WHERE u.role::text IN ('merchant_owner','merchant_staff','driver')
  ) staff_rows;

  RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_list_store_delivery_area_configuration_events(p_store_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE v_result jsonb;
BEGIN
  IF NOT private.is_admin() THEN RAISE EXCEPTION 'Administrator access required.'; END IF;
  SELECT coalesce(jsonb_agg(row_data ORDER BY created_at DESC),'[]'::jsonb)
  INTO v_result
  FROM (
    SELECT jsonb_build_object(
      'id',e.id,'store_id',e.store_id,'store_name',s.name,
      'area_id',e.delivery_area_fee_id,'area_name',daf.area_name,
      'event_type',e.event_type,'actor_user_id',e.actor_user_id,
      'actor_role',e.actor_role,'reason',e.reason,'details',e.details,
      'created_at',e.created_at
    ) AS row_data,e.created_at
    FROM public.store_delivery_area_configuration_events e
    LEFT JOIN public.stores s ON s.id=e.store_id
    LEFT JOIN public.delivery_area_fees daf ON daf.id=e.delivery_area_fee_id
    WHERE p_store_id IS NULL OR e.store_id=p_store_id OR e.store_id IS NULL
    ORDER BY e.created_at DESC
    LIMIT 100
  ) events;
  RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_list_store_delivery_radius_settings()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE v_result jsonb;
BEGIN
  IF NOT private.is_admin() THEN RAISE EXCEPTION 'Administrator access required.'; END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'store_id',s.id,'store_name',s.name,'store_address',s.address,
    'latitude',s.latitude,'longitude',s.longitude,
    'radius_km',s.delivery_radius_km,
    'areas',coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'area_id',daf.id,'area_name',daf.area_name,
        'latitude',daf.centre_latitude,'longitude',daf.centre_longitude,
        'distance_km',elig.distance_km,'eligible',elig.is_eligible,
        'excluded',elig.is_excluded,'coordinates_configured',elig.coordinates_configured,
        'status',ssa.status,'exclusion_reason',ex.reason
      ) ORDER BY daf.area_name)
      FROM public.delivery_area_fees daf
      CROSS JOIN LATERAL public.store_delivery_area_eligibility(s.id,daf.id) elig
      LEFT JOIN public.store_service_areas ssa
        ON ssa.store_id=s.id AND ssa.delivery_area_fee_id=daf.id
      LEFT JOIN public.store_delivery_area_exclusions ex
        ON ex.store_id=s.id AND ex.delivery_area_fee_id=daf.id
      WHERE daf.is_active=true OR ssa.id IS NOT NULL OR ex.id IS NOT NULL
    ),'[]'::jsonb)
  ) ORDER BY s.name),'[]'::jsonb)
  INTO v_result
  FROM public.stores s
  JOIN public.merchants m ON m.id=s.merchant_id
  WHERE m.verification_status='approved';
  RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_list_store_service_area_events(p_store_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE v_result jsonb;
BEGIN
  IF NOT private.is_admin() THEN RAISE EXCEPTION 'Administrator access required.'; END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'id',e.id,'area_name',daf.area_name,'event_type',e.event_type,
    'previous_status',e.previous_status,'new_status',e.new_status,
    'actor_user_id',e.actor_user_id,'actor_role',e.actor_role,
    'reason',e.reason,'created_at',e.created_at
  ) ORDER BY e.created_at DESC),'[]'::jsonb)
  INTO v_result
  FROM public.store_service_area_events e
  JOIN public.delivery_area_fees daf ON daf.id=e.delivery_area_fee_id
  WHERE e.store_id=p_store_id;
  RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_list_store_service_area_requests()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE v_result jsonb;
BEGIN
  IF NOT private.is_admin() THEN RAISE EXCEPTION 'Administrator access required.'; END IF;
  SELECT coalesce(jsonb_agg(row_data ORDER BY requested_at DESC),'[]'::jsonb)
  INTO v_result
  FROM (
    SELECT jsonb_build_object(
      'relationship_id',ssa.id,'store_id',s.id,'store_name',s.name,
      'merchant_id',m.id,'merchant_name',m.trading_name,
      'owner_user_id',m.owner_user_id,'area_id',daf.id,'area_name',daf.area_name,
      'status',ssa.status,'is_primary',ssa.is_primary,
      'requested_at',ssa.requested_at,'suspended_at',ssa.suspended_at,
      'review_note',ssa.review_note,'updated_at',ssa.updated_at
    ) AS row_data,ssa.requested_at
    FROM public.store_service_areas ssa
    JOIN public.stores s ON s.id=ssa.store_id
    JOIN public.merchants m ON m.id=s.merchant_id
    JOIN public.delivery_area_fees daf ON daf.id=ssa.delivery_area_fee_id
    WHERE ssa.status IN ('pending_approval','suspended_pending_review','restricted_by_admin')
  ) requests;
  RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_list_stores_for_review()
 RETURNS TABLE(store_id uuid, merchant_id uuid, store_name text, store_slug text, store_description text, store_category text, store_address text, store_phone text, delivery_area text, is_open boolean, is_published boolean, publication_review_status text, publication_review_notes text, publication_reviewed_at timestamp with time zone, merchant_name text, merchant_contact_person text, merchant_contact_email text, products jsonb, store_hours jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required';
  END IF;

  RETURN QUERY
  SELECT
    s.id,
    s.merchant_id,
    s.name,
    s.slug,
    s.description,
    s.category,
    s.address,
    s.phone,
    s.delivery_area,
    s.is_open,
    s.is_published,
    s.publication_review_status,
    s.publication_review_notes,
    s.publication_reviewed_at,
    m.trading_name,
    m.contact_person,
    m.contact_email,
    COALESCE((
      SELECT jsonb_agg(
        jsonb_build_object(
          'id', p.id,
          'name', p.name,
          'description', p.description,
          'category', pc.name,
          'price_cents', p.price_cents,
          'image_url', p.image_url,
          'is_available', p.is_available,
          'stock_quantity', p.stock_quantity
        )
        ORDER BY p.created_at DESC
      )
      FROM public.products p
      LEFT JOIN public.product_categories pc ON pc.id = p.category_id
      WHERE p.store_id = s.id
    ), '[]'::jsonb),
    COALESCE((
      SELECT jsonb_agg(
        jsonb_build_object(
          'weekday', sh.weekday,
          'opens_at', sh.opens_at,
          'closes_at', sh.closes_at,
          'is_closed', sh.is_closed
        )
        ORDER BY sh.weekday
      )
      FROM public.store_hours sh
      WHERE sh.store_id = s.id
    ), '[]'::jsonb)
  FROM public.stores s
  JOIN public.merchants m ON m.id = s.merchant_id
  ORDER BY s.created_at DESC;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_mark_delivery_area_notification_read(p_notification_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
BEGIN
  IF NOT private.is_admin() THEN RAISE EXCEPTION 'Administrator access required.'; END IF;
  INSERT INTO public.delivery_area_admin_notification_reads(notification_id,admin_user_id)
  SELECT p_notification_id,auth.uid()
  WHERE EXISTS (SELECT 1 FROM public.delivery_area_admin_notifications WHERE id=p_notification_id)
  ON CONFLICT(notification_id,admin_user_id) DO NOTHING;
  RETURN FOUND;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_mark_driver_earning_paid(p_earning_id uuid, p_payout_reference text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;
  IF length(trim(coalesce(p_payout_reference,''))) < 2 THEN
    RAISE EXCEPTION 'Enter the bank transfer or payout reference.';
  END IF;

  UPDATE public.driver_earnings
  SET status='paid',paid_at=now(),payout_reference=trim(p_payout_reference)
  WHERE id=p_earning_id AND status='outstanding';

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Outstanding driver earning not found.';
  END IF;

  UPDATE public.order_financial_ledger l
  SET driver_payout_state='paid',updated_at=now()
  FROM public.driver_earnings e
  WHERE e.id=p_earning_id AND l.order_id=e.order_id;

  RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_mark_driver_payout_paid(p_driver_id uuid, p_payout_reference text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE
  v_count integer;
  v_total integer;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;

  IF p_driver_id IS NULL THEN
    RAISE EXCEPTION 'Select a driver.';
  END IF;

  IF length(trim(coalesce(p_payout_reference,''))) < 2 THEN
    RAISE EXCEPTION 'Enter the bank transfer or payout reference.';
  END IF;

  WITH paid AS (
    UPDATE public.driver_earnings
    SET status='paid',
        paid_at=now(),
        payout_reference=trim(p_payout_reference)
    WHERE driver_id=p_driver_id
      AND status='outstanding'
    RETURNING order_id,amount_cents
  ),
  totals AS (
    SELECT count(*)::integer AS delivery_count,
           coalesce(sum(amount_cents),0)::integer AS total_cents
    FROM paid
  ),
  ledger_update AS (
    UPDATE public.order_financial_ledger l
    SET driver_payout_state='paid',updated_at=now()
    FROM paid p
    WHERE l.order_id=p.order_id
    RETURNING l.order_id
  )
  SELECT delivery_count,total_cents
  INTO v_count,v_total
  FROM totals;

  IF v_count=0 THEN
    RAISE EXCEPTION 'This driver has no outstanding completed deliveries to pay.';
  END IF;

  RETURN jsonb_build_object(
    'driver_id',p_driver_id,
    'deliveries_paid',v_count,
    'total_paid_cents',v_total,
    'payout_reference',trim(p_payout_reference)
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_mark_eft_payment_received(p_payment_id uuid, p_bank_statement_reference text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE
  v_payment public.payments%ROWTYPE;
  v_order public.orders%ROWTYPE;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;
  IF length(trim(coalesce(p_bank_statement_reference,''))) NOT BETWEEN 2 AND 120 THEN
    RAISE EXCEPTION 'Enter the bank statement or transaction reference.';
  END IF;

  SELECT * INTO v_payment
  FROM public.payments
  WHERE id=p_payment_id AND provider='manual_eft'
  FOR UPDATE;
  IF NOT FOUND OR v_payment.status<>'pending' THEN
    RAISE EXCEPTION 'Pending EFT payment not found. Refresh the list.';
  END IF;

  SELECT * INTO v_order
  FROM public.orders
  WHERE id=v_payment.order_id
  FOR UPDATE;
  IF NOT FOUND OR v_order.status<>'pending_payment' THEN
    RAISE EXCEPTION 'This order is no longer awaiting EFT payment.';
  END IF;

  UPDATE public.payments
  SET status='paid',
      bank_statement_reference=trim(p_bank_statement_reference),
      verified_by=auth.uid(),
      verified_at=now()
  WHERE id=p_payment_id;

  UPDATE public.orders
  SET status='placed',updated_at=now()
  WHERE id=v_order.id;

  UPDATE public.order_financial_ledger
  SET payment_state='paid',updated_at=now()
  WHERE order_id=v_order.id;

  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  VALUES(v_order.id,auth.uid(),'pending_payment','placed',
    'EFT funds verified in the Dash Express bank account. Bank reference: '||trim(p_bank_statement_reference));

  RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_mark_merchant_payout_paid(p_merchant_id uuid, p_payout_reference text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE
  v_payout_id uuid;
  v_count integer;
  v_total integer;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;
  IF p_merchant_id IS NULL THEN
    RAISE EXCEPTION 'Select a merchant.';
  END IF;
  IF length(trim(coalesce(p_payout_reference,''))) < 2 THEN
    RAISE EXCEPTION 'Enter the bank transfer or payout reference.';
  END IF;

  -- Serialize settlements for this merchant to prevent duplicate order allocation.
  PERFORM 1 FROM public.merchants WHERE id=p_merchant_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Merchant not found.';
  END IF;

  INSERT INTO public.merchant_payouts(
    merchant_id,amount_cents,order_count,payout_reference,created_by
  ) VALUES (
    p_merchant_id,0,0,trim(p_payout_reference),auth.uid()
  )
  RETURNING id INTO v_payout_id;

  INSERT INTO public.merchant_payout_items(payout_id,order_id,amount_cents)
  SELECT v_payout_id,l.order_id,l.food_subtotal_cents
  FROM public.order_financial_ledger l
  WHERE l.merchant_id=p_merchant_id
    AND l.fulfilment_state='completed'
    AND NOT EXISTS (
      SELECT 1 FROM public.merchant_payout_items i
      WHERE i.order_id=l.order_id
    )
  ORDER BY l.created_at
  ON CONFLICT(order_id) DO NOTHING;

  SELECT count(*)::integer,coalesce(sum(amount_cents),0)::integer
  INTO v_count,v_total
  FROM public.merchant_payout_items
  WHERE payout_id=v_payout_id;

  IF v_count=0 THEN
    RAISE EXCEPTION 'This merchant has no outstanding completed orders to settle.';
  END IF;

  UPDATE public.merchant_payouts
  SET amount_cents=v_total,order_count=v_count
  WHERE id=v_payout_id;

  RETURN jsonb_build_object(
    'payout_id',v_payout_id,
    'merchant_id',p_merchant_id,
    'orders_paid',v_count,
    'total_paid_cents',v_total,
    'payout_reference',trim(p_payout_reference)
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_mark_order_refund_paid(p_refund_id uuid, p_bank_transfer_reference text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE
  v_refund public.order_refunds%ROWTYPE;
  v_payment_id uuid;
BEGIN
  IF NOT private.is_admin() THEN RAISE EXCEPTION 'Administrator access required.'; END IF;
  IF length(trim(coalesce(p_bank_transfer_reference,''))) NOT BETWEEN 2 AND 120 THEN
    RAISE EXCEPTION 'Enter the bank transfer reference for the completed refund.';
  END IF;

  SELECT * INTO v_refund FROM public.order_refunds
  WHERE id=p_refund_id FOR UPDATE;

  IF NOT FOUND OR v_refund.status<>'approved' THEN
    RAISE EXCEPTION 'Approved refund not found. Approve the request before recording the transfer.';
  END IF;

  UPDATE public.payments SET status='refunded'
  WHERE id=v_refund.payment_id AND status='paid'
  RETURNING id INTO v_payment_id;

  IF v_payment_id IS NULL THEN
    RAISE EXCEPTION 'The associated EFT payment is not in paid status. Review the payment before recording a refund.';
  END IF;

  UPDATE public.order_refunds
  SET status='refunded',refunded_at=now(),
      bank_transfer_reference=trim(p_bank_transfer_reference),
      recorded_by=auth.uid()
  WHERE id=p_refund_id;

  UPDATE public.order_financial_ledger
  SET payment_state='refunded',updated_at=now()
  WHERE order_id=v_refund.order_id;

  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  SELECT o.id,auth.uid(),o.status,o.status,
    'EFT refund (food subtotal and delivery fee; service fee excluded) transferred to customer. Bank reference: '||trim(p_bank_transfer_reference)
  FROM public.orders o WHERE o.id=v_refund.order_id;

  RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_review_driver_application(p_application_id uuid, p_decision text, p_review_notes text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE
  v_application public.driver_applications%ROWTYPE;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;

  IF p_decision NOT IN ('approved','rejected','under_review') THEN
    RAISE EXCEPTION 'Choose approved, rejected or under review.';
  END IF;

  SELECT * INTO v_application
  FROM public.driver_applications
  WHERE id = p_application_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Driver application not found.';
  END IF;

  IF p_decision='approved' AND lower(v_application.vehicle_type) IN ('motorcycle','car','small van')
     AND NOT v_application.has_valid_drivers_licence THEN
    RAISE EXCEPTION 'A valid driving licence is required for this vehicle type.';
  END IF;

  IF p_decision='approved' AND EXISTS (
    SELECT 1 FROM public.users
    WHERE id=v_application.user_id AND role IN ('merchant_owner','merchant_staff','admin')
  ) THEN
    RAISE EXCEPTION 'This account is already assigned to another account type.';
  END IF;

  UPDATE public.driver_applications
  SET application_status = p_decision,
      review_notes = nullif(trim(coalesce(p_review_notes,'')),''),
      reviewed_by = auth.uid(),
      reviewed_at = now(),
      updated_at = now()
  WHERE id = p_application_id;

  IF p_decision = 'approved' THEN
    INSERT INTO public.drivers(user_id, verification_status, vehicle_type, registration_plate, is_available)
    VALUES (v_application.user_id, 'approved', v_application.vehicle_type, v_application.registration_plate, false)
    ON CONFLICT (user_id) DO UPDATE
      SET verification_status = 'approved',
          vehicle_type = EXCLUDED.vehicle_type,
          registration_plate = EXCLUDED.registration_plate,
          is_available = false,
          updated_at = now();

    UPDATE public.users SET role = 'driver', is_active = true
    WHERE id = v_application.user_id;
  ELSIF p_decision = 'rejected' THEN
    UPDATE public.drivers SET verification_status = 'rejected', is_available = false, updated_at = now()
    WHERE user_id = v_application.user_id;
  END IF;

  RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_review_store(p_store_id uuid, p_decision text, p_review_notes text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE
  v_store public.stores%ROWTYPE;
  v_product_count integer;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required';
  END IF;

  IF p_decision NOT IN ('approved','changes_requested','unpublished') THEN
    RAISE EXCEPTION 'Invalid store review decision';
  END IF;

  SELECT * INTO v_store
  FROM public.stores
  WHERE id = p_store_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Store not found';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.merchants m
    WHERE m.id = v_store.merchant_id
      AND m.verification_status = 'approved'
  ) THEN
    RAISE EXCEPTION 'The merchant must be approved before the store can be published';
  END IF;

  IF p_decision = 'approved' THEN
    IF nullif(trim(v_store.name), '') IS NULL
      OR nullif(trim(v_store.category), '') IS NULL
      OR nullif(trim(v_store.address), '') IS NULL
      OR nullif(trim(coalesce(v_store.phone, '')), '') IS NULL
      OR nullif(trim(coalesce(v_store.delivery_area, '')), '') IS NULL THEN
      RAISE EXCEPTION 'Complete the store name, category, address, phone number and delivery area before publishing';
    END IF;

    SELECT count(*) INTO v_product_count
    FROM public.products p
    WHERE p.store_id = p_store_id
      AND p.is_available = true
      AND nullif(trim(p.name), '') IS NOT NULL
      AND p.price_cents > 0;

    IF v_product_count = 0 THEN
      RAISE EXCEPTION 'Add at least one available menu item with a valid price before publishing';
    END IF;
  END IF;

  UPDATE public.stores
  SET is_published = (p_decision = 'approved'),
      publication_review_status = CASE
        WHEN p_decision = 'approved' THEN 'approved'
        WHEN p_decision = 'changes_requested' THEN 'changes_requested'
        ELSE 'pending'
      END,
      publication_review_notes = nullif(trim(coalesce(p_review_notes, '')), ''),
      publication_reviewed_by = auth.uid(),
      publication_reviewed_at = now()
  WHERE id = p_store_id;

  RETURN p_store_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_review_store_service_area(p_store_id uuid, p_delivery_area_fee_id uuid, p_decision text, p_reason text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE
  v_relation public.store_service_areas%ROWTYPE;
  v_area_name text;
  v_store_name text;
  v_owner_user_id uuid;
  v_new_status text;
  v_event_type text;
  v_notification_type text;
  v_title text;
  v_message text;
BEGIN
  IF NOT private.is_admin() THEN RAISE EXCEPTION 'Administrator access required.'; END IF;
  IF p_decision NOT IN ('approve','reject','confirm_removal','restore','restrict') THEN
    RAISE EXCEPTION 'Invalid delivery-area review decision.';
  END IF;
  IF length(trim(coalesce(p_reason,'')))>500 THEN
    RAISE EXCEPTION 'Review reason must be 500 characters or fewer.';
  END IF;

  SELECT * INTO v_relation
  FROM public.store_service_areas
  WHERE store_id=p_store_id AND delivery_area_fee_id=p_delivery_area_fee_id
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Restaurant delivery-area request not found.'; END IF;

  SELECT area_name INTO v_area_name FROM public.delivery_area_fees WHERE id=p_delivery_area_fee_id;
  SELECT s.name,m.owner_user_id INTO v_store_name,v_owner_user_id
  FROM public.stores s JOIN public.merchants m ON m.id=s.merchant_id
  WHERE s.id=p_store_id;

  IF p_decision='approve' THEN
    IF v_relation.status<>'pending_approval' THEN RAISE EXCEPTION 'Only pending additions can be approved.'; END IF;
    IF NOT EXISTS (SELECT 1 FROM public.delivery_area_fees WHERE id=p_delivery_area_fee_id AND is_active=true) THEN
      RAISE EXCEPTION 'The delivery area itself is disabled. Enable the area before approving restaurant coverage.';
    END IF;
    v_new_status:='active';v_event_type:='approved';
    v_notification_type:='service_area_approved';v_title:='Delivery area approved';
    v_message:='Dash Express approved delivery coverage for '||v_area_name||'.';
  ELSIF p_decision='reject' THEN
    IF v_relation.status<>'pending_approval' THEN RAISE EXCEPTION 'Only pending additions can be rejected.'; END IF;
    v_new_status:='rejected';v_event_type:='rejected';
    v_notification_type:='service_area_rejected';v_title:='Delivery area request declined';
    v_message:='Dash Express did not approve delivery coverage for '||v_area_name||'.';
  ELSIF p_decision='confirm_removal' THEN
    IF v_relation.status<>'suspended_pending_review' THEN RAISE EXCEPTION 'Only suspended areas can have their removal confirmed.'; END IF;
    v_new_status:='removed';v_event_type:='removal_confirmed';
    v_notification_type:='service_area_removal_confirmed';v_title:='Delivery area removal confirmed';
    v_message:='Dash Express confirmed that your restaurant no longer serves '||v_area_name||'.';
  ELSIF p_decision='restore' THEN
    IF v_relation.status NOT IN ('suspended_pending_review','restricted_by_admin') THEN
      RAISE EXCEPTION 'Only suspended or restricted areas can be restored.';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.delivery_area_fees WHERE id=p_delivery_area_fee_id AND is_active=true) THEN
      RAISE EXCEPTION 'The delivery area itself is disabled. Activate the area before restoring restaurant coverage.';
    END IF;
    v_new_status:='active';v_event_type:='restored_by_admin';
    v_notification_type:='service_area_restored';v_title:='Delivery area restored';
    v_message:='Dash Express restored delivery coverage for '||v_area_name||'. Your restaurant can receive new orders from this area.';
  ELSE
    IF v_relation.status='removed' THEN RAISE EXCEPTION 'A removed area cannot be restricted.'; END IF;
    v_new_status:='restricted_by_admin';v_event_type:='restricted_by_admin';
    v_notification_type:='service_area_restricted';v_title:='Delivery area restricted';
    v_message:='Dash Express has restricted delivery coverage for '||v_area_name||'.';
  END IF;

  UPDATE public.store_service_areas
  SET status=v_new_status,reviewed_by=auth.uid(),reviewed_at=now(),
      review_note=nullif(trim(coalesce(p_reason,'')),''),updated_at=now()
  WHERE id=v_relation.id;

  INSERT INTO public.store_service_area_events(
    store_service_area_id,store_id,delivery_area_fee_id,event_type,
    previous_status,new_status,actor_user_id,actor_role,reason
  ) VALUES(v_relation.id,p_store_id,p_delivery_area_fee_id,v_event_type,
    v_relation.status,v_new_status,auth.uid(),'admin',nullif(trim(coalesce(p_reason,'')),''));

  INSERT INTO public.merchant_notifications(
    recipient_user_id,store_id,notification_type,title,message,metadata
  ) VALUES(
    v_owner_user_id,p_store_id,v_notification_type,v_title,v_message,
    jsonb_build_object('store_id',p_store_id,'area_id',p_delivery_area_fee_id,'area_name',v_area_name,'status',v_new_status,'administrator_id',auth.uid(),'reason',nullif(trim(coalesce(p_reason,'')),''))
  );

  RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_save_delivery_area_alias(p_delivery_area_fee_id uuid, p_alias_name text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE v_id uuid; v_key text;
BEGIN
  IF NOT private.is_admin() THEN RAISE EXCEPTION 'Administrator access required.'; END IF;
  IF length(trim(coalesce(p_alias_name,''))) NOT BETWEEN 2 AND 120 THEN
    RAISE EXCEPTION 'Enter a valid delivery-area alias.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.delivery_area_fees WHERE id=p_delivery_area_fee_id) THEN
    RAISE EXCEPTION 'Canonical delivery area not found.';
  END IF;
  v_key:=lower(regexp_replace(trim(p_alias_name),'[[:space:]]+',' ','g'));
  IF EXISTS (SELECT 1 FROM public.delivery_area_fees WHERE lower(regexp_replace(trim(area_name), '[[:space:]]+', ' ', 'g'))=v_key AND id<>p_delivery_area_fee_id) THEN
    RAISE EXCEPTION 'This name is already the canonical name of another delivery area.';
  END IF;
  INSERT INTO public.delivery_area_aliases(delivery_area_fee_id,alias_name,created_by)
  VALUES(p_delivery_area_fee_id,trim(p_alias_name),auth.uid())
  ON CONFLICT(alias_key) DO UPDATE
    SET delivery_area_fee_id=EXCLUDED.delivery_area_fee_id,
        alias_name=EXCLUDED.alias_name
  RETURNING id INTO v_id;
  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_save_delivery_area_fee(p_area_name text, p_fee_cents integer, p_is_active boolean DEFAULT true)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE v_id uuid;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;
  IF length(trim(coalesce(p_area_name,''))) NOT BETWEEN 2 AND 120 THEN
    RAISE EXCEPTION 'Enter a valid delivery area name.';
  END IF;
  IF p_fee_cents IS NULL OR p_fee_cents < 0 OR p_fee_cents > 1000000 THEN
    RAISE EXCEPTION 'Enter a delivery fee between R0.00 and R10,000.00.';
  END IF;

  INSERT INTO public.delivery_area_fees(area_name,fee_cents,is_active,updated_at,updated_by)
  VALUES(trim(p_area_name),p_fee_cents,coalesce(p_is_active,true),now(),auth.uid())
  ON CONFLICT (area_key) DO UPDATE
    SET area_name=EXCLUDED.area_name,
        fee_cents=EXCLUDED.fee_cents,
        is_active=EXCLUDED.is_active,
        updated_at=now(),
        updated_by=auth.uid()
  RETURNING id INTO v_id;
  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_set_staff_account_status(p_user_id uuid, p_is_active boolean, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE
  v_user public.users%ROWTYPE;
  v_reason text := trim(coalesce(p_reason,''));
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;
  IF p_user_id IS NULL OR p_is_active IS NULL THEN
    RAISE EXCEPTION 'Select a staff account and an account action.';
  END IF;
  IF length(v_reason) NOT BETWEEN 3 AND 500 THEN
    RAISE EXCEPTION 'Enter a reason between 3 and 500 characters.';
  END IF;

  SELECT * INTO v_user
  FROM public.users
  WHERE id=p_user_id
  FOR UPDATE;

  IF NOT FOUND OR v_user.role::text NOT IN ('merchant_owner','merchant_staff','driver') THEN
    RAISE EXCEPTION 'The selected account is not an eligible merchant or driver account.';
  END IF;

  IF v_user.is_active=p_is_active THEN
    RAISE EXCEPTION 'This account already has the requested status.';
  END IF;

  IF NOT p_is_active AND v_user.role::text='driver' AND EXISTS (
    SELECT 1
    FROM public.deliveries d
    JOIN public.orders o ON o.id=d.order_id
    JOIN public.drivers dr ON dr.id=d.driver_id
    WHERE dr.user_id=p_user_id
      AND o.status IN ('assigned','picked_up','in_transit')
  ) THEN
    RAISE EXCEPTION 'This driver has an active delivery. Reassign or resolve it before suspending the account.';
  END IF;

  IF NOT p_is_active AND v_user.role::text IN ('merchant_owner','merchant_staff') AND EXISTS (
    SELECT 1
    FROM public.merchants m
    JOIN public.stores s ON s.merchant_id=m.id
    JOIN public.orders o ON o.store_id=s.id
    WHERE m.owner_user_id=p_user_id
      AND o.status IN ('placed','accepted','preparing','ready_for_pickup')
  ) THEN
    RAISE EXCEPTION 'This merchant has orders still being prepared or awaiting pickup. Resolve those orders before suspending the account.';
  END IF;

  UPDATE public.users
  SET is_active=p_is_active,
      suspended_at=CASE WHEN p_is_active THEN NULL ELSE now() END,
      suspension_reason=CASE WHEN p_is_active THEN NULL ELSE v_reason END
  WHERE id=p_user_id;

  IF v_user.role::text='driver' AND NOT p_is_active THEN
    UPDATE public.drivers SET is_available=false, updated_at=now()
    WHERE user_id=p_user_id;
  ELSIF v_user.role::text IN ('merchant_owner','merchant_staff') AND NOT p_is_active THEN
    UPDATE public.stores s
    SET is_open=false, is_published=false
    FROM public.merchants m
    WHERE m.id=s.merchant_id AND m.owner_user_id=p_user_id;
  END IF;

  INSERT INTO public.staff_account_status_events(
    staff_user_id,changed_by,old_is_active,new_is_active,reason
  ) VALUES (
    p_user_id,auth.uid(),v_user.is_active,p_is_active,v_reason
  );

  RETURN jsonb_build_object(
    'user_id',p_user_id,
    'is_active',p_is_active,
    'role',v_user.role::text,
    'message',CASE WHEN p_is_active
      THEN 'Account reactivated. Merchant stores remain unpublished and closed until reviewed.'
      ELSE 'Account suspended. Dash Express portal access has been disabled.'
    END
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_set_store_delivery_area_exclusion(p_store_id uuid, p_delivery_area_fee_id uuid, p_excluded boolean, p_reason text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE v_reason text;
BEGIN
  IF NOT private.is_admin() THEN RAISE EXCEPTION 'Administrator access required.'; END IF;
  v_reason:=nullif(trim(coalesce(p_reason,'')),'');
  IF p_excluded AND (v_reason IS NULL OR length(v_reason)<3 OR length(v_reason)>500) THEN
    RAISE EXCEPTION 'Provide a reason of 3 to 500 characters for excluding an area.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.stores WHERE id=p_store_id) THEN
    RAISE EXCEPTION 'Restaurant not found.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.delivery_area_fees WHERE id=p_delivery_area_fee_id) THEN
    RAISE EXCEPTION 'Delivery area not found.';
  END IF;
  IF p_excluded THEN
    INSERT INTO public.store_delivery_area_exclusions(
      store_id,delivery_area_fee_id,reason,created_by
    ) VALUES(p_store_id,p_delivery_area_fee_id,v_reason,auth.uid())
    ON CONFLICT(store_id,delivery_area_fee_id) DO UPDATE
      SET reason=EXCLUDED.reason,created_by=EXCLUDED.created_by,updated_at=now();
    INSERT INTO public.store_delivery_area_configuration_events(
      store_id,delivery_area_fee_id,event_type,actor_user_id,actor_role,reason
    ) VALUES(p_store_id,p_delivery_area_fee_id,'area_excluded',auth.uid(),'admin',v_reason);
  ELSE
    DELETE FROM public.store_delivery_area_exclusions
    WHERE store_id=p_store_id AND delivery_area_fee_id=p_delivery_area_fee_id;
    INSERT INTO public.store_delivery_area_configuration_events(
      store_id,delivery_area_fee_id,event_type,actor_user_id,actor_role,reason
    ) VALUES(p_store_id,p_delivery_area_fee_id,'area_exclusion_removed',auth.uid(),'admin',
      coalesce(v_reason,'Administrator removed the delivery-area exclusion.'));
  END IF;
  RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_update_delivery_area_centre(p_delivery_area_fee_id uuid, p_latitude numeric, p_longitude numeric)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
BEGIN
  IF NOT private.is_admin() THEN RAISE EXCEPTION 'Administrator access required.'; END IF;
  IF p_latitude IS NULL OR p_longitude IS NULL
     OR p_latitude NOT BETWEEN -90 AND 90
     OR p_longitude NOT BETWEEN -180 AND 180 THEN
    RAISE EXCEPTION 'Enter valid delivery-area centre coordinates.';
  END IF;
  UPDATE public.delivery_area_fees
  SET centre_latitude=p_latitude,centre_longitude=p_longitude
  WHERE id=p_delivery_area_fee_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Delivery area not found.'; END IF;
  INSERT INTO public.store_delivery_area_configuration_events(
    delivery_area_fee_id,event_type,actor_user_id,actor_role,details
  ) VALUES(p_delivery_area_fee_id,'area_centre_updated',auth.uid(),'admin',
    jsonb_build_object('latitude',p_latitude,'longitude',p_longitude));
  RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_update_eft_bank_settings(p_account_holder text, p_bank_name text, p_account_number text, p_account_type text, p_branch_code text, p_payment_instructions text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;
  IF length(trim(coalesce(p_account_holder,''))) NOT BETWEEN 2 AND 120
    OR length(trim(coalesce(p_bank_name,''))) NOT BETWEEN 2 AND 100
    OR length(trim(coalesce(p_account_number,''))) NOT BETWEEN 4 AND 40
    OR length(trim(coalesce(p_account_type,''))) NOT BETWEEN 2 AND 60
    OR length(trim(coalesce(p_branch_code,''))) NOT BETWEEN 2 AND 20
    OR length(trim(coalesce(p_payment_instructions,''))) NOT BETWEEN 5 AND 500 THEN
    RAISE EXCEPTION 'Complete all EFT bank details and payment instructions.';
  END IF;

  UPDATE public.eft_bank_settings
  SET account_holder=trim(p_account_holder),
      bank_name=trim(p_bank_name),
      account_number=trim(p_account_number),
      account_type=trim(p_account_type),
      branch_code=trim(p_branch_code),
      payment_instructions=trim(p_payment_instructions),
      is_configured=true,
      updated_at=now(),
      updated_by=auth.uid()
  WHERE singleton=true;
  RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_update_financial_settings(p_service_fee_basis_points integer, p_driver_earning_cents integer)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required.';
  END IF;
  -- p_service_fee_basis_points is retained for RPC compatibility but is no longer used.
  IF p_driver_earning_cents IS NULL OR p_driver_earning_cents NOT BETWEEN 0 AND 100000 THEN
    RAISE EXCEPTION 'Driver earnings must be between R0.00 and R1,000.00 per delivery.';
  END IF;

  UPDATE public.platform_financial_settings
  SET service_fee_basis_points=0,
      driver_earning_cents=p_driver_earning_cents,
      updated_at=now(),
      updated_by=auth.uid()
  WHERE singleton=true;

  RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_update_store_delivery_radius(p_store_id uuid, p_radius_km integer)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
BEGIN
  IF NOT private.is_admin() THEN RAISE EXCEPTION 'Administrator access required.'; END IF;
  IF p_radius_km NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'Delivery radius must be between 1 km and 100 km.';
  END IF;
  UPDATE public.stores SET delivery_radius_km=p_radius_km WHERE id=p_store_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Restaurant not found.'; END IF;
  INSERT INTO public.store_delivery_area_configuration_events(
    store_id,event_type,actor_user_id,actor_role,details
  ) VALUES(p_store_id,'radius_updated',auth.uid(),'admin',
    jsonb_build_object('radius_km',p_radius_km));
  RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_update_store_location(p_store_id uuid, p_latitude numeric, p_longitude numeric, p_reason text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
BEGIN
  IF NOT private.is_admin() THEN RAISE EXCEPTION 'Administrator access required.'; END IF;
  IF p_latitude IS NULL OR p_longitude IS NULL
     OR p_latitude NOT BETWEEN -90 AND 90
     OR p_longitude NOT BETWEEN -180 AND 180 THEN
    RAISE EXCEPTION 'Enter valid restaurant coordinates.';
  END IF;
  UPDATE public.stores SET latitude=p_latitude,longitude=p_longitude WHERE id=p_store_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Restaurant not found.'; END IF;
  INSERT INTO public.store_delivery_area_configuration_events(
    store_id,event_type,actor_user_id,actor_role,reason,details
  ) VALUES(p_store_id,'store_location_updated',auth.uid(),'admin',
    nullif(trim(coalesce(p_reason,'')),''),
    jsonb_build_object('latitude',p_latitude,'longitude',p_longitude));
  RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.cancel_customer_order(p_tracking_token uuid, p_reason text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE
  v_order public.orders%ROWTYPE;
  v_payment public.payments%ROWTYPE;
  v_reason text;
BEGIN
  IF p_tracking_token IS NULL THEN
    RAISE EXCEPTION 'A valid order tracking code is required.';
  END IF;

  SELECT * INTO v_order
  FROM public.orders
  WHERE guest_access_token=p_tracking_token
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'No order was found for that tracking code.';
  END IF;

  IF v_order.status='pending_payment' THEN
    v_reason := 'Customer cancelled before EFT payment was verified.';
    UPDATE public.orders SET status='cancelled',updated_at=now() WHERE id=v_order.id;
    UPDATE public.products p
    SET stock_quantity=p.stock_quantity+oi.quantity
    FROM public.order_items oi
    WHERE oi.order_id=v_order.id AND oi.product_id=p.id AND p.stock_quantity IS NOT NULL;
    UPDATE public.payments SET status='failed'
    WHERE order_id=v_order.id AND provider='manual_eft' AND status='pending';
    UPDATE public.order_financial_ledger SET payment_state='failed',updated_at=now()
    WHERE order_id=v_order.id AND payment_state='pending';

  ELSIF v_order.status='placed' THEN
    SELECT * INTO v_payment
    FROM public.payments
    WHERE order_id=v_order.id AND provider='manual_eft'
    FOR UPDATE;

    IF NOT FOUND OR v_payment.status<>'paid' OR v_payment.verified_at IS NULL THEN
      RAISE EXCEPTION 'This paid order is not eligible for a cancellation request.';
    END IF;

    IF now() < v_order.created_at + interval '15 minutes' THEN
      RAISE EXCEPTION 'You can request cancellation 15 minutes after placing your order.';
    END IF;

    IF length(trim(coalesce(p_reason,''))) NOT BETWEEN 3 AND 500 THEN
      RAISE EXCEPTION 'Select a cancellation reason before submitting your request.';
    END IF;

    v_reason := 'Customer requested cancellation after the merchant acceptance window. Reason: '||trim(p_reason);
    PERFORM private.create_order_refund_request(
      v_order.id,
      trim(p_reason)
    );

    UPDATE public.orders SET status='cancelled',updated_at=now() WHERE id=v_order.id;
    UPDATE public.products p
    SET stock_quantity=p.stock_quantity+oi.quantity
    FROM public.order_items oi
    WHERE oi.order_id=v_order.id AND oi.product_id=p.id AND p.stock_quantity IS NOT NULL;

  ELSE
    RAISE EXCEPTION 'This order cannot be cancelled online. If the order has already been accepted, contact Dash Express for assistance.';
  END IF;

  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  VALUES(v_order.id,auth.uid(),v_order.status,'cancelled',v_reason);

  RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.delivery_area_distance_km(p_latitude_a numeric, p_longitude_a numeric, p_latitude_b numeric, p_longitude_b numeric)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE STRICT
AS $function$
  SELECT round((
    6371.0088 * 2 * asin(least(1::numeric,sqrt(
      power(sin(radians((p_latitude_b-p_latitude_a)::double precision)/2),2)
      + cos(radians(p_latitude_a::double precision))
      * cos(radians(p_latitude_b::double precision))
      * power(sin(radians((p_longitude_b-p_longitude_a)::double precision)/2),2)
    )))
  )::numeric,3);
$function$;

CREATE OR REPLACE FUNCTION public.driver_accept_delivery(p_order_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_driver public.drivers%ROWTYPE;
  v_order public.orders%ROWTYPE;
  v_delivery_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required.'; END IF;

  SELECT d.* INTO v_driver
  FROM public.drivers d
  JOIN public.users u ON u.id=d.user_id
  WHERE d.user_id=auth.uid()
    AND d.verification_status='approved'
    AND d.is_available=true
    AND u.role='driver'
    AND u.is_active=true
  FOR UPDATE OF d;

  IF NOT FOUND THEN RAISE EXCEPTION 'Go online using an approved driver account before accepting a delivery.'; END IF;

  SELECT * INTO v_order FROM public.orders WHERE id=p_order_id FOR UPDATE;
  IF NOT FOUND OR v_order.status <> 'ready_for_pickup' THEN
    RAISE EXCEPTION 'This delivery is no longer available.';
  END IF;

  INSERT INTO public.deliveries(order_id,driver_id,assigned_at)
  VALUES(p_order_id,v_driver.id,now())
  ON CONFLICT (order_id) DO UPDATE
    SET driver_id=EXCLUDED.driver_id, assigned_at=now()
    WHERE public.deliveries.driver_id IS NULL
  RETURNING id INTO v_delivery_id;

  IF v_delivery_id IS NULL THEN
    RAISE EXCEPTION 'Another driver has already accepted this delivery.';
  END IF;

  UPDATE public.orders SET status='assigned',updated_at=now() WHERE id=p_order_id;
  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  VALUES(p_order_id,auth.uid(),'ready_for_pickup','assigned','A delivery driver accepted the order.');

  RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.driver_get_workspace()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_driver public.drivers%ROWTYPE;
  v_queue jsonb;
  v_active jsonb;
  v_history jsonb;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required.'; END IF;

  SELECT d.* INTO v_driver
  FROM public.drivers d
  JOIN public.users u ON u.id = d.user_id
  WHERE d.user_id = auth.uid()
    AND d.verification_status = 'approved'
    AND u.role = 'driver'
    AND u.is_active = true
  LIMIT 1;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'This account is not an approved driver.';
  END IF;

  SELECT coalesce(jsonb_agg(row_data ORDER BY created_at ASC),'[]'::jsonb)
  INTO v_queue
  FROM (
    SELECT
      o.created_at,
      jsonb_build_object(
        'id',o.id,'order_number',o.order_number,'status',o.status,
        'created_at',o.created_at,'delivery_fee_cents',o.delivery_fee_cents,'driver_earning_cents',coalesce(o.driver_earning_cents_snapshot,2000),
        'store_name',s.name,'store_address',s.address,
        'customer_name',coalesce(o.guest_name,a.recipient_name,'Customer'),
        'customer_phone',coalesce(o.guest_phone,a.phone),
        'delivery_address',a.address_line,'delivery_area',coalesce(o.delivery_area,a.city),
        'delivery_instructions',coalesce(o.delivery_instructions,a.delivery_instructions),
        'items',coalesce((SELECT jsonb_agg(jsonb_build_object('name',oi.product_name_snapshot,'quantity',oi.quantity) ORDER BY oi.id)
          FROM public.order_items oi WHERE oi.order_id=o.id),'[]'::jsonb)
      ) AS row_data
    FROM public.orders o
    JOIN public.stores s ON s.id=o.store_id
    LEFT JOIN public.customer_addresses a ON a.id=o.address_id
    WHERE o.status='ready_for_pickup'
      AND s.is_published=true
      AND EXISTS (
        SELECT 1 FROM public.driver_applications da
        WHERE da.user_id=v_driver.user_id
          AND da.application_status='approved'
          AND lower(regexp_replace(trim(da.residential_area), '[[:space:]]+', ' ', 'g')) =
              lower(regexp_replace(trim(coalesce(o.delivery_area,a.city,'')), '[[:space:]]+', ' ', 'g'))
      )
  ) q;

  SELECT coalesce(jsonb_agg(row_data ORDER BY created_at DESC),'[]'::jsonb)
  INTO v_active
  FROM (
    SELECT o.created_at,
      jsonb_build_object(
        'id',o.id,'order_number',o.order_number,'status',o.status,
        'created_at',o.created_at,'delivery_fee_cents',o.delivery_fee_cents,'driver_earning_cents',coalesce(o.driver_earning_cents_snapshot,2000),
        'store_name',s.name,'store_address',s.address,
        'customer_name',coalesce(o.guest_name,a.recipient_name,'Customer'),
        'customer_phone',coalesce(o.guest_phone,a.phone),
        'delivery_address',a.address_line,'delivery_area',coalesce(o.delivery_area,a.city),
        'delivery_instructions',coalesce(o.delivery_instructions,a.delivery_instructions),
        'items',coalesce((SELECT jsonb_agg(jsonb_build_object('name',oi.product_name_snapshot,'quantity',oi.quantity) ORDER BY oi.id)
          FROM public.order_items oi WHERE oi.order_id=o.id),'[]'::jsonb)
      ) AS row_data
    FROM public.deliveries d
    JOIN public.orders o ON o.id=d.order_id
    JOIN public.stores s ON s.id=o.store_id
    LEFT JOIN public.customer_addresses a ON a.id=o.address_id
    WHERE d.driver_id=v_driver.id AND o.status IN ('assigned','picked_up','in_transit')
  ) q;

  SELECT coalesce(jsonb_agg(row_data ORDER BY created_at DESC),'[]'::jsonb)
  INTO v_history
  FROM (
    SELECT o.created_at,
      jsonb_build_object(
        'id',o.id,'order_number',o.order_number,'status',o.status,
        'created_at',o.created_at,'delivered_at',d.delivered_at,
        'delivery_fee_cents',o.delivery_fee_cents,'driver_earning_cents',coalesce(o.driver_earning_cents_snapshot,2000),'store_name',s.name,
        'delivery_address',a.address_line,'delivery_area',coalesce(o.delivery_area,a.city)
      ) AS row_data
    FROM public.deliveries d
    JOIN public.orders o ON o.id=d.order_id
    JOIN public.stores s ON s.id=o.store_id
    LEFT JOIN public.customer_addresses a ON a.id=o.address_id
    WHERE d.driver_id=v_driver.id AND o.status='delivered'
    ORDER BY d.delivered_at DESC NULLS LAST
    LIMIT 30
  ) q;

  RETURN jsonb_build_object(
    'driver',jsonb_build_object('id',v_driver.id,'vehicle_type',v_driver.vehicle_type,
      'registration_plate',v_driver.registration_plate,'is_available',v_driver.is_available),
    'queue',v_queue,'active',v_active,'history',v_history
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.driver_set_availability(p_is_available boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required.'; END IF;

  UPDATE public.drivers d
  SET is_available = p_is_available, updated_at = now()
  FROM public.users u
  WHERE d.user_id = auth.uid()
    AND u.id = d.user_id
    AND u.role = 'driver'
    AND u.is_active = true
    AND d.verification_status = 'approved';

  IF NOT FOUND THEN
    RAISE EXCEPTION 'This account is not an approved driver.';
  END IF;

  IF NOT p_is_available AND EXISTS (
    SELECT 1 FROM public.deliveries d
    JOIN public.orders o ON o.id = d.order_id
    JOIN public.drivers dr ON dr.id = d.driver_id
    WHERE dr.user_id = auth.uid()
      AND o.status IN ('assigned','picked_up','in_transit')
  ) THEN
    RAISE EXCEPTION 'Complete your active delivery before going offline.';
  END IF;

  RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.driver_update_delivery_status(p_order_id uuid, p_new_status text, p_note text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_driver public.drivers%ROWTYPE;
  v_order public.orders%ROWTYPE;
  v_next_status public.order_status;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required.'; END IF;
  IF p_new_status='delivered' THEN
    RAISE EXCEPTION 'A valid customer delivery PIN is required to complete this order.';
  END IF;

  SELECT * INTO v_driver FROM public.drivers
  WHERE user_id=auth.uid() AND verification_status='approved';
  IF NOT FOUND THEN RAISE EXCEPTION 'Approved driver account required.'; END IF;

  SELECT o.* INTO v_order
  FROM public.orders o JOIN public.deliveries d ON d.order_id=o.id
  WHERE o.id=p_order_id AND d.driver_id=v_driver.id
  FOR UPDATE OF o;
  IF NOT FOUND THEN RAISE EXCEPTION 'This delivery is not assigned to your account.'; END IF;

  IF v_order.status='assigned' AND p_new_status='picked_up' THEN
    v_next_status := 'picked_up';
  ELSIF v_order.status='picked_up' AND p_new_status='in_transit' THEN
    v_next_status := 'in_transit';
  ELSE
    RAISE EXCEPTION 'This delivery cannot move to that status.';
  END IF;

  UPDATE public.orders SET status=v_next_status,updated_at=now() WHERE id=p_order_id;
  UPDATE public.deliveries
  SET picked_up_at=CASE WHEN v_next_status='picked_up' THEN now() ELSE picked_up_at END,
      delivery_notes=coalesce(nullif(trim(coalesce(p_note,'')),''),delivery_notes)
  WHERE order_id=p_order_id AND driver_id=v_driver.id;
  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  VALUES(p_order_id,auth.uid(),v_order.status,v_next_status,nullif(trim(coalesce(p_note,'')),''));
  RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.driver_verify_delivery_pin(p_order_id uuid, p_pin text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions', 'pg_temp'
AS $function$
DECLARE
  v_driver public.drivers%ROWTYPE;
  v_order public.orders%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required.'; END IF;
  IF coalesce(p_pin,'') !~ '^[0-9]{6}$' THEN RAISE EXCEPTION 'Enter the six-digit customer PIN.'; END IF;

  SELECT * INTO v_driver FROM public.drivers
  WHERE user_id=auth.uid() AND verification_status='approved';
  IF NOT FOUND THEN RAISE EXCEPTION 'Approved driver account required.'; END IF;

  SELECT o.* INTO v_order
  FROM public.orders o JOIN public.deliveries d ON d.order_id=o.id
  WHERE o.id=p_order_id AND d.driver_id=v_driver.id
  FOR UPDATE OF o;
  IF NOT FOUND THEN RAISE EXCEPTION 'This delivery is not assigned to your account.'; END IF;
  IF v_order.status <> 'in_transit' THEN RAISE EXCEPTION 'The order must be in transit before delivery can be confirmed.'; END IF;
  IF v_order.delivery_pin_verified_at IS NOT NULL THEN RAISE EXCEPTION 'This delivery has already been confirmed.'; END IF;
  IF v_order.delivery_pin_attempts >= 5 THEN RAISE EXCEPTION 'PIN verification is locked after five incorrect attempts. Contact support.'; END IF;
  IF v_order.delivery_pin IS NULL OR v_order.delivery_pin <> p_pin THEN
    UPDATE public.orders SET delivery_pin_attempts=delivery_pin_attempts+1 WHERE id=p_order_id;
    RETURN false;
  END IF;

  UPDATE public.orders
  SET status='delivered',delivery_pin_verified_at=now(),updated_at=now()
  WHERE id=p_order_id;
  UPDATE public.deliveries SET delivered_at=now()
  WHERE order_id=p_order_id AND driver_id=v_driver.id;
  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  VALUES(p_order_id,auth.uid(),'in_transit','delivered','Delivery confirmed using the customer PIN.');
  RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.enforce_account_type_exclusivity()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_user_id uuid;
  v_role text;
  v_conflict boolean := false;
BEGIN
  IF TG_TABLE_NAME = 'users' THEN
    IF NEW.role IS NOT DISTINCT FROM OLD.role THEN
      RETURN NEW;
    END IF;
    v_user_id := NEW.id;
    PERFORM pg_advisory_xact_lock(hashtextextended(v_user_id::text, 0));

    IF NEW.role = 'merchant_owner' THEN
      SELECT EXISTS (
        SELECT 1 FROM public.driver_applications WHERE user_id = v_user_id
      ) INTO v_conflict;
      IF v_conflict THEN
        RAISE EXCEPTION 'This account is registered for driver applications and cannot be changed to a merchant account.';
      END IF;
    ELSIF NEW.role = 'driver' THEN
      SELECT EXISTS (
        SELECT 1 FROM public.merchant_applications WHERE user_id = v_user_id
      ) INTO v_conflict;
      IF v_conflict THEN
        RAISE EXCEPTION 'This account is registered for merchant applications and cannot be changed to a driver account.';
      END IF;
    END IF;
    RETURN NEW;
  END IF;

  v_user_id := NEW.user_id;
  PERFORM pg_advisory_xact_lock(hashtextextended(v_user_id::text, 0));

  SELECT role INTO v_role
  FROM public.users
  WHERE id = v_user_id;

  IF TG_TABLE_NAME = 'merchant_applications' THEN
    IF v_role = 'driver' OR EXISTS (
      SELECT 1 FROM public.driver_applications WHERE user_id = v_user_id
    ) THEN
      RAISE EXCEPTION 'This account is reserved for driver registration. A separate account is required for merchant registration.';
    END IF;
  ELSIF TG_TABLE_NAME = 'driver_applications' THEN
    IF v_role = 'merchant_owner' OR EXISTS (
      SELECT 1 FROM public.merchant_applications WHERE user_id = v_user_id
    ) THEN
      RAISE EXCEPTION 'This account is reserved for merchant registration. A separate account is required for driver registration.';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.enforce_merchant_store_limit()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_owner_user_id uuid;
  v_store_count integer;
BEGIN
  SELECT m.owner_user_id
  INTO v_owner_user_id
  FROM public.merchants m
  WHERE m.id = NEW.merchant_id;

  IF v_owner_user_id IS NULL THEN
    RAISE EXCEPTION 'A valid merchant account is required for this store';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(v_owner_user_id::text, 0));

  SELECT count(*)::integer
  INTO v_store_count
  FROM public.stores s
  JOIN public.merchants m ON m.id = s.merchant_id
  WHERE m.owner_user_id = v_owner_user_id;

  IF v_store_count >= 3 THEN
    RAISE EXCEPTION 'Each approved merchant account can operate a maximum of three stores';
  END IF;

  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.enforce_order_delivery_radius()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_store public.stores%ROWTYPE;
  v_address public.customer_addresses%ROWTYPE;
  v_area_id uuid;
  v_area public.delivery_area_fees%ROWTYPE;
  v_elig record;
  v_customer_distance numeric;
BEGIN
  SELECT * INTO v_store FROM public.stores WHERE id=NEW.store_id;
  SELECT * INTO v_address FROM public.customer_addresses WHERE id=NEW.address_id;
  v_area_id:=public.resolve_delivery_area_fee_id(NEW.delivery_area);
  IF v_area_id IS NULL THEN
    RAISE EXCEPTION 'The selected delivery area could not be resolved.';
  END IF;
  SELECT * INTO v_area FROM public.delivery_area_fees WHERE id=v_area_id;
  IF NOT FOUND OR NOT v_area.is_active THEN
    RAISE EXCEPTION 'The selected delivery area is not active.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.store_delivery_area_exclusions x
    WHERE x.store_id=NEW.store_id AND x.delivery_area_fee_id=v_area_id
  ) THEN
    RAISE EXCEPTION 'This restaurant cannot deliver to the selected area.';
  END IF;

  SELECT * INTO v_elig
  FROM public.store_delivery_area_eligibility(NEW.store_id,v_area_id);
  IF coalesce(v_elig.coordinates_configured,false) AND NOT coalesce(v_elig.is_eligible,false) THEN
    RAISE EXCEPTION 'The selected delivery area is outside this restaurant''s approved delivery radius.';
  END IF;

  IF v_store.latitude IS NOT NULL AND v_store.longitude IS NOT NULL
     AND (v_address.latitude IS NULL OR v_address.longitude IS NULL) THEN
    RAISE EXCEPTION 'Add a delivery GPS pin or resolve your written address on the map before placing this order.';
  END IF;

  IF v_store.latitude IS NOT NULL AND v_store.longitude IS NOT NULL
     AND v_address.latitude IS NOT NULL AND v_address.longitude IS NOT NULL THEN
    v_customer_distance:=public.delivery_area_distance_km(
      v_store.latitude,v_store.longitude,v_address.latitude,v_address.longitude
    );
    IF v_customer_distance>v_store.delivery_radius_km THEN
      RAISE EXCEPTION 'The delivery address is % km away, outside this restaurant''s % km delivery radius.',
        round(v_customer_distance,1),v_store.delivery_radius_km;
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.enforce_store_service_area_radius()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE v_elig record;
BEGIN
  IF NEW.status IN ('pending_approval','active')
     AND (TG_OP='INSERT' OR OLD.status IS DISTINCT FROM NEW.status) THEN
    SELECT * INTO v_elig
    FROM public.store_delivery_area_eligibility(NEW.store_id,NEW.delivery_area_fee_id);
    IF NOT FOUND OR NOT coalesce(v_elig.coordinates_configured,false) THEN
      RAISE EXCEPTION 'Restaurant and delivery-area map coordinates must be configured before this area can be requested or activated.';
    END IF;
    IF NOT coalesce(v_elig.is_eligible,false) THEN
      RAISE EXCEPTION 'This delivery area is outside the restaurant radius or excluded by an administrator.';
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_checkout_fee_quote(p_area text, p_subtotal_cents integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_delivery_fee integer;
  v_service_fee integer := 1000;
BEGIN
  IF p_subtotal_cents IS NULL OR p_subtotal_cents < 0 THEN
    RAISE EXCEPTION 'Invalid food subtotal.';
  END IF;
  SELECT fee_cents INTO v_delivery_fee
  FROM public.delivery_area_fees
  WHERE id=public.resolve_delivery_area_fee_id(p_area) AND is_active=true
  LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'Delivery has not been configured for this area yet.'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.platform_financial_settings WHERE singleton=true) THEN
    RAISE EXCEPTION 'Dash Express financial settings have not been configured.';
  END IF;
  RETURN jsonb_build_object(
    'food_subtotal_cents',p_subtotal_cents,
    'service_fee_basis_points',0,
    'service_fee_cents',v_service_fee,
    'delivery_fee_cents',v_delivery_fee,
    'total_cents',p_subtotal_cents+v_service_fee+v_delivery_fee
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_customer_order_status(p_tracking_token uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT jsonb_build_object(
    'order_number',o.order_number,
    'status',o.status,
    'updated_at',o.updated_at,
    'created_at',o.created_at,
    'store_name',s.name,
    'total_cents',o.total_cents,
    'payment_method',o.payment_method,
    'payment_status',pay.status,
    'payment_reference',pay.provider_reference,
    'payment_verified_at',pay.verified_at,
    'refund',CASE WHEN r.id IS NULL THEN NULL ELSE jsonb_build_object(
      'status',r.status,
      'amount_cents',r.amount_cents,
      'reason',r.reason,
      'requested_at',r.requested_at,
      'approved_at',r.approved_at,
      'refunded_at',r.refunded_at,
      'bank_transfer_reference',r.bank_transfer_reference
    ) END,
    'eft_bank_details',CASE WHEN pay.status='pending' THEN public.get_public_eft_bank_details() ELSE NULL END,
    'delivery_pin',CASE WHEN o.status IN ('assigned','picked_up','in_transit') THEN o.delivery_pin ELSE NULL END,
    'items',coalesce((
      SELECT jsonb_agg(jsonb_build_object('name',oi.product_name_snapshot,'quantity',oi.quantity) ORDER BY oi.id)
      FROM public.order_items oi WHERE oi.order_id=o.id
    ),'[]'::jsonb),
    'events',coalesce((
      SELECT jsonb_agg(jsonb_build_object('from_status',oe.from_status,'to_status',oe.to_status,'created_at',oe.created_at) ORDER BY oe.created_at,oe.id)
      FROM public.order_events oe WHERE oe.order_id=o.id
    ),'[]'::jsonb)
  )
  FROM public.orders o
  JOIN public.stores s ON s.id=o.store_id
  LEFT JOIN public.payments pay ON pay.order_id=o.id AND pay.provider='manual_eft'
  LEFT JOIN public.order_refunds r ON r.order_id=o.id
  WHERE o.guest_access_token=p_tracking_token
  LIMIT 1;
$function$;

CREATE OR REPLACE FUNCTION public.get_daily_best_sellers(p_delivery_area_key text, p_limit integer DEFAULT 8)
 RETURNS TABLE(product_id uuid, units_sold bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH local_day AS (
    SELECT
      date_trunc('day', now() AT TIME ZONE 'Africa/Johannesburg')
        AT TIME ZONE 'Africa/Johannesburg' AS starts_at
  )
  SELECT
    oi.product_id,
    sum(oi.quantity)::bigint AS units_sold
  FROM public.orders AS o
  JOIN public.order_items AS oi ON oi.order_id = o.id
  JOIN public.products AS p ON p.id = oi.product_id
  JOIN public.stores AS s ON s.id = o.store_id
  JOIN public.merchants AS m ON m.id = s.merchant_id AND m.verification_status = 'approved'
  CROSS JOIN local_day AS d
  WHERE p_delivery_area_key IS NOT NULL
    AND s.delivery_area_key = lower(regexp_replace(trim(p_delivery_area_key), '\s+', ' ', 'g'))
    AND s.is_published = true
    AND s.is_open = true
    AND p.is_available = true
    AND o.created_at >= d.starts_at
    AND o.created_at < d.starts_at + interval '1 day'
    AND o.status::text NOT IN ('cancelled', 'failed')
  GROUP BY oi.product_id
  ORDER BY units_sold DESC, oi.product_id
  LIMIT greatest(1, least(coalesce(p_limit, 8), 20));
$function$;

CREATE OR REPLACE FUNCTION public.get_delivery_fee_for_area(p_area text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT jsonb_build_object(
    'area_name', area_name,
    'fee_cents', fee_cents
  )
  FROM public.delivery_area_fees
  WHERE area_key = lower(regexp_replace(trim(coalesce(p_area,'')), '\\s+', ' ', 'g'))
    AND is_active = true
  LIMIT 1;
$function$;

CREATE OR REPLACE FUNCTION public.get_my_customer_notifications()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE
  v_notifications jsonb;
BEGIN
  IF auth.uid() IS NULL OR NOT private.is_customer_account(auth.uid()) THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'DASH_CUSTOMER_ACCOUNT_REQUIRED';
  END IF;

  SELECT coalesce(jsonb_agg(notification ORDER BY event_created_at DESC), '[]'::jsonb)
  INTO v_notifications
  FROM (
    SELECT
      jsonb_build_object(
        'event_id', oe.id,
        'order_number', o.order_number,
        'store_name', s.name,
        'status', oe.to_status::text,
        'note', oe.note,
        'created_at', oe.created_at
      ) AS notification,
      oe.created_at AS event_created_at
    FROM public.order_events oe
    JOIN public.orders o ON o.id = oe.order_id
    JOIN public.stores s ON s.id = o.store_id
    WHERE o.customer_id = auth.uid()
    ORDER BY oe.created_at DESC
    LIMIT 30
  ) customer_updates;

  RETURN v_notifications;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_my_customer_orders()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE
  v_orders jsonb;
BEGIN
  IF auth.uid() IS NULL OR NOT private.is_customer_account(auth.uid()) THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'DASH_CUSTOMER_ACCOUNT_REQUIRED';
  END IF;

  SELECT coalesce(jsonb_agg(order_row ORDER BY order_created_at DESC), '[]'::jsonb)
  INTO v_orders
  FROM (
    SELECT
      jsonb_build_object(
        'id', o.id,
        'order_number', o.order_number,
        'status', o.status,
        'created_at', o.created_at,
        'updated_at', o.updated_at,
        'store_name', s.name,
        'subtotal_cents', o.subtotal_cents,
        'delivery_fee_cents', o.delivery_fee_cents,
        'service_fee_cents', o.service_fee_cents,
        'discount_cents', o.discount_cents,
        'total_cents', o.total_cents,
        'delivery_area', coalesce(o.delivery_area, a.city),
        'address_line', a.address_line,
        'delivery_instructions', o.delivery_instructions,
        'delivery_pin', CASE
          WHEN o.status IN ('assigned', 'picked_up', 'in_transit') THEN o.delivery_pin
          ELSE NULL
        END,
        'tracking_token', o.guest_access_token,
        'items', coalesce((
          SELECT jsonb_agg(
            jsonb_build_object(
              'name', oi.product_name_snapshot,
              'quantity', oi.quantity,
              'unit_price_cents', oi.unit_price_cents,
              'line_total_cents', oi.line_total_cents
            ) ORDER BY oi.id
          )
          FROM public.order_items oi
          WHERE oi.order_id = o.id
        ), '[]'::jsonb)
      ) AS order_row,
      o.created_at AS order_created_at
    FROM public.orders o
    JOIN public.stores s ON s.id = o.store_id
    LEFT JOIN public.customer_addresses a ON a.id = o.address_id
    WHERE o.customer_id = auth.uid()
    ORDER BY o.created_at DESC
    LIMIT 50
  ) customer_orders;

  RETURN v_orders;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_my_customer_profile()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'auth', 'private', 'pg_temp'
AS $function$
DECLARE
  v_profile public.customer_profiles%ROWTYPE;
  v_email text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sign in required.';
  END IF;
  IF NOT private.is_customer_account(auth.uid()) THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'DASH_CUSTOMER_ACCOUNT_REQUIRED';
  END IF;

  SELECT email INTO v_email FROM auth.users WHERE id=auth.uid();
  SELECT * INTO v_profile
  FROM public.customer_profiles
  WHERE user_id=auth.uid();

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'full_name',coalesce((SELECT full_name FROM public.users WHERE id=auth.uid()),''),
      'phone',coalesce((SELECT phone FROM public.users WHERE id=auth.uid()),''),
      'email',v_email,
      'address_line','','gate_number','','delivery_area',
      'latitude',NULL,'longitude',NULL
    );
  END IF;

  RETURN jsonb_build_object(
    'full_name',v_profile.full_name,
    'phone',v_profile.phone,
    'email',v_email,
    'address_line',coalesce(v_profile.address_line,''),
    'gate_number',coalesce(v_profile.gate_number,''),
    'delivery_area',coalesce(v_profile.delivery_area,''),
    'latitude',v_profile.latitude,
    'longitude',v_profile.longitude,
    'updated_at',v_profile.updated_at
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_public_eft_bank_details()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT CASE WHEN is_configured THEN jsonb_build_object(
    'account_holder',account_holder,
    'bank_name',bank_name,
    'account_number',account_number,
    'account_type',account_type,
    'branch_code',branch_code,
    'payment_instructions',payment_instructions
  ) ELSE NULL END
  FROM public.eft_bank_settings
  WHERE singleton=true;
$function$;

CREATE OR REPLACE FUNCTION public.get_store_service_area_availability(p_area text)
 RETURNS TABLE(store_id uuid, is_available boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT s.id,(
    coalesce(daf.is_active,false)
    AND EXISTS (
      SELECT 1
      FROM public.store_service_areas ssa
      CROSS JOIN LATERAL public.store_delivery_area_eligibility(s.id,daf.id) elig
      WHERE ssa.store_id=s.id AND ssa.delivery_area_fee_id=daf.id
        AND ssa.status='active'
        AND NOT elig.is_excluded
        AND (
          NOT elig.coordinates_configured
          OR elig.is_eligible
        )
    )
  ) AS is_available
  FROM public.stores s
  JOIN public.merchants m ON m.id=s.merchant_id AND m.verification_status='approved'
  LEFT JOIN public.delivery_area_fees daf
    ON daf.id=public.resolve_delivery_area_fee_id(p_area)
  WHERE s.is_published=true;
$function$;

CREATE OR REPLACE FUNCTION public.handle_new_auth_user()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
    INSERT INTO public.users (
        id,
        email,
        phone,
        full_name,
        role,
        is_active
    )
    VALUES (
        NEW.id,
        NEW.email,
        NEW.phone,
        COALESCE(
            NULLIF(NEW.raw_user_meta_data ->> 'full_name', ''),
            NULLIF(NEW.raw_user_meta_data ->> 'name', ''),
            NULLIF(split_part(COALESCE(NEW.email, ''), '@', 1), ''),
            NEW.phone,
            'New user'
        ),
        'customer'::public.account_role,
        true
    )
    ON CONFLICT (id) DO UPDATE
    SET
        email = EXCLUDED.email,
        phone = EXCLUDED.phone;

    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.is_customer_account()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
  SELECT auth.uid() IS NOT NULL
    AND private.is_customer_account(auth.uid());
$function$;

CREATE OR REPLACE FUNCTION public.merchant_get_notifications()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE v_result jsonb;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required.'; END IF;
  SELECT coalesce(jsonb_agg(row_data ORDER BY created_at DESC),'[]'::jsonb)
  INTO v_result
  FROM (
    SELECT jsonb_build_object(
      'id',id,'type',notification_type,'title',title,'message',message,
      'metadata',metadata,'created_at',created_at,'read_at',read_at
    ) AS row_data,created_at
    FROM public.merchant_notifications
    WHERE recipient_user_id=auth.uid()
    ORDER BY created_at DESC LIMIT 50
  ) n;
  RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.merchant_get_orders()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE v_orders jsonb;
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.users
    WHERE id=auth.uid()
      AND role::text IN ('merchant_owner','merchant_staff')
      AND is_active=true
  ) THEN
    RAISE EXCEPTION 'This Dash Express merchant account is inactive or unavailable.';
  END IF;

  SELECT coalesce(jsonb_agg(order_row ORDER BY created_at DESC),'[]'::jsonb)
  INTO v_orders
  FROM (
    SELECT
      o.id,o.order_number,o.status,o.created_at,o.subtotal_cents,
      o.delivery_fee_cents,o.total_cents,o.customer_note,
      coalesce(o.guest_name,'Customer') AS customer_name,
      o.guest_phone AS customer_phone,
      a.address_line,a.city AS delivery_area,a.delivery_instructions,
      coalesce((
        SELECT jsonb_agg(jsonb_build_object(
          'name',oi.product_name_snapshot,
          'quantity',oi.quantity,
          'unit_price_cents',oi.unit_price_cents,
          'line_total_cents',oi.line_total_cents
        ) ORDER BY oi.id)
        FROM public.order_items oi WHERE oi.order_id=o.id
      ),'[]'::jsonb) AS items,
      o.created_at AS sort_created_at
    FROM public.orders o
    JOIN public.stores s ON s.id=o.store_id
    JOIN public.merchants m ON m.id=s.merchant_id
    LEFT JOIN public.customer_addresses a ON a.id=o.address_id
    WHERE m.owner_user_id=auth.uid()
      AND o.status IN ('placed','accepted','preparing','ready_for_pickup','assigned','picked_up','in_transit','cancelled','delivered')
  ) AS order_row;

  RETURN v_orders;
END;
$function$;

CREATE OR REPLACE FUNCTION public.merchant_get_store_orders(p_store_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_orders jsonb;
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.users
    WHERE id=auth.uid()
      AND role::text IN ('merchant_owner','merchant_staff')
      AND is_active=true
  ) THEN
    RAISE EXCEPTION 'This Dash Express merchant account is inactive or unavailable.';
  END IF;

  IF NOT public.merchant_owns_store(p_store_id) THEN
    RAISE EXCEPTION 'You are not authorised to view orders for this store.';
  END IF;

  SELECT coalesce(jsonb_agg(order_row ORDER BY created_at DESC),'[]'::jsonb)
  INTO v_orders
  FROM (
    SELECT
      o.id,o.order_number,o.status,o.created_at,o.subtotal_cents,
      o.delivery_fee_cents,o.total_cents,o.customer_note,
      coalesce(o.guest_name,'Customer') AS customer_name,
      o.guest_phone AS customer_phone,
      a.address_line,a.city AS delivery_area,a.delivery_instructions,
      coalesce((
        SELECT jsonb_agg(jsonb_build_object(
          'name',oi.product_name_snapshot,
          'quantity',oi.quantity,
          'unit_price_cents',oi.unit_price_cents,
          'line_total_cents',oi.line_total_cents
        ) ORDER BY oi.id)
        FROM public.order_items oi WHERE oi.order_id=o.id
      ),'[]'::jsonb) AS items,
      o.created_at AS sort_created_at
    FROM public.orders o
    LEFT JOIN public.customer_addresses a ON a.id=o.address_id
    WHERE o.store_id=p_store_id
      AND o.status IN ('placed','accepted','preparing','ready_for_pickup','assigned','picked_up','in_transit','cancelled','delivered')
  ) AS order_row;

  RETURN v_orders;
END;
$function$;

CREATE OR REPLACE FUNCTION public.merchant_get_store_service_areas(p_store_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE v_result jsonb;
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.stores s
    JOIN public.merchants m ON m.id=s.merchant_id
    WHERE s.id=p_store_id AND m.owner_user_id=auth.uid()
      AND m.verification_status='approved'
  ) THEN
    RAISE EXCEPTION 'Approved store-owner access required.';
  END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'area_id',daf.id,'area_name',daf.area_name,
    'delivery_fee_cents',daf.fee_cents,'area_enabled',daf.is_active,
    'status',ssa.status,'is_primary',coalesce(ssa.is_primary,false),
    'requested_at',ssa.requested_at,'reviewed_at',ssa.reviewed_at,
    'review_note',ssa.review_note,'distance_km',elig.distance_km,
    'is_excluded',elig.is_excluded,'is_eligible',elig.is_eligible,
    'coordinates_configured',elig.coordinates_configured
  ) ORDER BY daf.area_name),'[]'::jsonb)
  INTO v_result
  FROM public.delivery_area_fees daf
  CROSS JOIN LATERAL public.store_delivery_area_eligibility(p_store_id,daf.id) elig
  LEFT JOIN public.store_service_areas ssa
    ON ssa.store_id=p_store_id AND ssa.delivery_area_fee_id=daf.id
  WHERE daf.is_active=true
    AND (elig.is_eligible OR ssa.id IS NOT NULL);
  RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.merchant_is_approved(p_merchant_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.merchants AS m
    WHERE m.id = p_merchant_id
      AND m.verification_status = 'approved'
  );
$function$;

CREATE OR REPLACE FUNCTION public.merchant_mark_notification_read(p_notification_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required.'; END IF;
  UPDATE public.merchant_notifications SET read_at=coalesce(read_at,now())
  WHERE id=p_notification_id AND recipient_user_id=auth.uid();
  RETURN FOUND;
END;
$function$;

CREATE OR REPLACE FUNCTION public.merchant_owns_store(p_store_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.stores s
    JOIN public.merchants m ON m.id=s.merchant_id
    JOIN public.users u ON u.id=m.owner_user_id
    WHERE s.id=p_store_id
      AND m.owner_user_id=auth.uid()
      AND m.verification_status='approved'
      AND u.role::text IN ('merchant_owner','merchant_staff')
      AND u.is_active=true
  );
$function$;

CREATE OR REPLACE FUNCTION public.merchant_request_service_area(p_store_id uuid, p_delivery_area_fee_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE
  v_area public.delivery_area_fees%ROWTYPE;
  v_relation public.store_service_areas%ROWTYPE;
  v_id uuid;
  v_store_name text;
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.stores s
    JOIN public.merchants m ON m.id=s.merchant_id
    WHERE s.id=p_store_id AND m.owner_user_id=auth.uid()
      AND m.verification_status='approved'
  ) THEN
    RAISE EXCEPTION 'Approved store-owner access required.';
  END IF;

  SELECT * INTO v_area FROM public.delivery_area_fees
  WHERE id=p_delivery_area_fee_id AND is_active=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'Choose an active delivery area.'; END IF;

  SELECT * INTO v_relation FROM public.store_service_areas
  WHERE store_id=p_store_id AND delivery_area_fee_id=p_delivery_area_fee_id
  FOR UPDATE;

  IF FOUND THEN
    IF v_relation.status IN ('active','pending_approval','suspended_pending_review','restricted_by_admin') THEN
      RAISE EXCEPTION 'This delivery area already has a request or an active restriction.';
    END IF;
    UPDATE public.store_service_areas
    SET status='pending_approval',requested_by=auth.uid(),requested_at=now(),
        reviewed_by=NULL,reviewed_at=NULL,review_note=NULL,
        suspended_by=NULL,suspended_at=NULL,updated_at=now()
    WHERE id=v_relation.id RETURNING id INTO v_id;
    INSERT INTO public.store_service_area_events(
      store_service_area_id,store_id,delivery_area_fee_id,event_type,
      previous_status,new_status,actor_user_id,actor_role
    ) VALUES(v_relation.id,p_store_id,p_delivery_area_fee_id,'re_requested',
      v_relation.status,'pending_approval',auth.uid(),'merchant');
  ELSE
    INSERT INTO public.store_service_areas(
      store_id,delivery_area_fee_id,status,requested_by,requested_at
    ) VALUES(p_store_id,p_delivery_area_fee_id,'pending_approval',auth.uid(),now())
    RETURNING id INTO v_id;
    INSERT INTO public.store_service_area_events(
      store_service_area_id,store_id,delivery_area_fee_id,event_type,
      previous_status,new_status,actor_user_id,actor_role
    ) VALUES(v_id,p_store_id,p_delivery_area_fee_id,'requested',
      NULL,'pending_approval',auth.uid(),'merchant');
  END IF;

  SELECT name INTO v_store_name FROM public.stores WHERE id=p_store_id;
  INSERT INTO public.delivery_area_admin_notifications(
    store_id,notification_type,title,message,metadata
  ) VALUES(
    p_store_id,'service_area_request','New delivery-area request',
    coalesce(v_store_name,'A restaurant')||' requested permission to serve '||v_area.area_name||'.',
    jsonb_build_object('store_id',p_store_id,'area_id',p_delivery_area_fee_id,'area_name',v_area.area_name,'status','pending_approval')
  );
  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.merchant_suspend_service_area(p_store_id uuid, p_delivery_area_fee_id uuid, p_reason text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE
  v_relation public.store_service_areas%ROWTYPE;
  v_area_name text;
  v_store_name text;
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.stores s
    JOIN public.merchants m ON m.id=s.merchant_id
    WHERE s.id=p_store_id AND m.owner_user_id=auth.uid()
      AND m.verification_status='approved'
  ) THEN
    RAISE EXCEPTION 'Approved store-owner access required.';
  END IF;

  SELECT * INTO v_relation FROM public.store_service_areas
  WHERE store_id=p_store_id AND delivery_area_fee_id=p_delivery_area_fee_id
    AND status='active'
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Only an active delivery area can be suspended.'; END IF;

  UPDATE public.store_service_areas
  SET status='suspended_pending_review',suspended_by=auth.uid(),
      suspended_at=now(),updated_at=now()
  WHERE id=v_relation.id;

  SELECT area_name INTO v_area_name FROM public.delivery_area_fees WHERE id=p_delivery_area_fee_id;
  SELECT name INTO v_store_name FROM public.stores WHERE id=p_store_id;

  INSERT INTO public.store_service_area_events(
    store_service_area_id,store_id,delivery_area_fee_id,event_type,
    previous_status,new_status,actor_user_id,actor_role,reason
  ) VALUES(v_relation.id,p_store_id,p_delivery_area_fee_id,'owner_suspended',
    'active','suspended_pending_review',auth.uid(),'merchant',nullif(trim(coalesce(p_reason,'')), ''));

  INSERT INTO public.delivery_area_admin_notifications(
    store_id,notification_type,title,message,metadata
  ) VALUES(
    p_store_id,'service_area_suspended','Restaurant suspended a delivery area',
    coalesce(v_store_name,'A restaurant')||' immediately stopped serving '||coalesce(v_area_name,'a delivery area')||'. Administrator review is required.',
    jsonb_build_object('store_id',p_store_id,'area_id',p_delivery_area_fee_id,'area_name',v_area_name,'reason',nullif(trim(coalesce(p_reason,'')),''),'status','suspended_pending_review')
  );
  RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.merchant_update_order_status(p_order_id uuid, p_new_status text, p_note text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
DECLARE
  v_order public.orders%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required.'; END IF;

  SELECT o.* INTO v_order
  FROM public.orders o
  JOIN public.stores s ON s.id=o.store_id
  JOIN public.merchants m ON m.id=s.merchant_id
  WHERE o.id=p_order_id AND m.owner_user_id=auth.uid()
  FOR UPDATE OF o;

  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found for this merchant.'; END IF;

  IF NOT (
    (v_order.status='placed' AND p_new_status IN ('accepted','cancelled'))
    OR (v_order.status='accepted' AND p_new_status IN ('preparing','cancelled'))
    OR (v_order.status='preparing' AND p_new_status='ready_for_pickup')
  ) THEN
    RAISE EXCEPTION 'This order cannot be moved to that status.';
  END IF;

  IF p_new_status='cancelled' THEN
    UPDATE public.products p
    SET stock_quantity=p.stock_quantity+oi.quantity
    FROM public.order_items oi
    WHERE oi.order_id=v_order.id AND oi.product_id=p.id AND p.stock_quantity IS NOT NULL;

    PERFORM private.create_order_refund_request(
      v_order.id,
      'Food business cancelled the order. Full verified EFT refund required.'
    );
  END IF;

  UPDATE public.orders SET status=p_new_status::order_status,updated_at=now()
  WHERE id=v_order.id;

  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  VALUES(v_order.id,auth.uid(),v_order.status,p_new_status::order_status,
    coalesce(nullif(trim(coalesce(p_note,'')),''),CASE WHEN p_new_status='cancelled' THEN 'Food business cancelled the order.' ELSE NULL END));

  RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.merchant_update_store_location(p_store_id uuid, p_latitude numeric, p_longitude numeric)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.stores s
    JOIN public.merchants m ON m.id=s.merchant_id
    WHERE s.id=p_store_id AND m.owner_user_id=auth.uid()
      AND m.verification_status='approved'
  ) THEN
    RAISE EXCEPTION 'Approved store-owner access required.';
  END IF;
  IF p_latitude IS NULL OR p_longitude IS NULL
     OR p_latitude NOT BETWEEN -90 AND 90
     OR p_longitude NOT BETWEEN -180 AND 180 THEN
    RAISE EXCEPTION 'Choose a valid restaurant location on the map.';
  END IF;
  UPDATE public.stores
  SET latitude=p_latitude,longitude=p_longitude
  WHERE id=p_store_id;
  INSERT INTO public.store_delivery_area_configuration_events(
    store_id,event_type,actor_user_id,actor_role,details
  ) VALUES(
    p_store_id,'store_location_updated',auth.uid(),'merchant',
    jsonb_build_object('latitude',p_latitude,'longitude',p_longitude)
  );
  RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.place_customer_order(p_customer_name text, p_customer_phone text, p_customer_email text, p_address_line text, p_delivery_area text, p_delivery_instructions text, p_latitude numeric, p_longitude numeric, p_items jsonb, p_customer_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions', 'pg_temp'
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
  v_store_id uuid;
  v_store public.stores%ROWTYPE;
  v_product public.products%ROWTYPE;
  v_item jsonb;
  v_lines jsonb := '[]'::jsonb;
  v_qty integer;
  v_product_id uuid;
  v_subtotal integer := 0;
  v_delivery_fee integer := 0;
  v_address_id uuid;
  v_order_id uuid;
  v_order_number bigint;
  v_token uuid;
  v_random bytea := gen_random_bytes(4);
  v_pin text := lpad(mod(
    get_byte(v_random,0)::bigint*16777216 + get_byte(v_random,1)::bigint*65536 +
    get_byte(v_random,2)::bigint*256 + get_byte(v_random,3)::bigint,1000000
  )::text,6,'0');
  v_pin_hash text;
  v_area_fee_id uuid;
  v_store_service_area_id uuid;
  v_name text := trim(coalesce(p_customer_name,''));
  v_phone text := trim(coalesce(p_customer_phone,''));
  v_email text := nullif(trim(coalesce(p_customer_email,'')),'');
BEGIN
  IF length(v_name) NOT BETWEEN 2 AND 120 THEN RAISE EXCEPTION 'Enter the recipient name.'; END IF;
  IF length(v_phone) NOT BETWEEN 7 AND 30 THEN RAISE EXCEPTION 'Enter a valid mobile number.'; END IF;
  IF length(trim(coalesce(p_address_line,''))) NOT BETWEEN 5 AND 300 THEN RAISE EXCEPTION 'Enter the delivery address.'; END IF;
  IF length(trim(coalesce(p_delivery_area,''))) NOT BETWEEN 2 AND 120 THEN RAISE EXCEPTION 'Enter the delivery area.'; END IF;
  IF coalesce(jsonb_typeof(p_items),'') <> 'array' OR jsonb_array_length(p_items) NOT BETWEEN 1 AND 30 THEN
    RAISE EXCEPTION 'Your basket is empty or contains too many items.';
  END IF;

  v_area_fee_id := public.resolve_delivery_area_fee_id(p_delivery_area);
  IF v_area_fee_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.delivery_area_fees
    WHERE id=v_area_fee_id AND is_active=true
  ) THEN
    RAISE EXCEPTION 'Delivery is not configured for the selected area.';
  END IF;

  IF v_user_id IS NOT NULL THEN
    INSERT INTO public.users(id,email,phone,full_name,role)
    VALUES(v_user_id,coalesce(v_email,auth.jwt()->>'email'),v_phone,v_name,'customer')
    ON CONFLICT (id) DO UPDATE
      SET email=coalesce(EXCLUDED.email,public.users.email),
          phone=coalesce(EXCLUDED.phone,public.users.phone),
          full_name=EXCLUDED.full_name;
  END IF;

  FOR v_item IN SELECT value FROM jsonb_array_elements(p_items)
  LOOP
    v_product_id := (v_item->>'product_id')::uuid;
    v_qty := (v_item->>'quantity')::integer;
    IF v_qty NOT BETWEEN 1 AND 20 THEN RAISE EXCEPTION 'Each item quantity must be between 1 and 20.'; END IF;

    SELECT p.* INTO v_product FROM public.products p WHERE p.id=v_product_id FOR UPDATE;
    IF NOT FOUND OR NOT v_product.is_available THEN
      RAISE EXCEPTION 'One of the selected menu items is no longer available. Refresh your basket.';
    END IF;
    IF v_product.stock_quantity IS NOT NULL AND v_product.stock_quantity < v_qty THEN
      RAISE EXCEPTION 'There is not enough stock for %.',v_product.name;
    END IF;

    IF v_store_id IS NULL THEN
      v_store_id := v_product.store_id;
      SELECT * INTO v_store FROM public.stores WHERE id=v_store_id FOR UPDATE;
      IF NOT FOUND OR NOT v_store.is_published OR NOT v_store.is_open THEN
        RAISE EXCEPTION 'This food business is not currently accepting orders.';
      END IF;
      SELECT ssa.id INTO v_store_service_area_id
      FROM public.store_service_areas ssa
      WHERE ssa.store_id=v_store_id
        AND ssa.delivery_area_fee_id=v_area_fee_id
        AND ssa.status='active'
      FOR UPDATE;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'This food business does not deliver to the selected area.';
      END IF;
      SELECT fee_cents INTO v_delivery_fee
      FROM public.delivery_area_fees
      WHERE id=v_area_fee_id AND is_active=true;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'Delivery is not configured for the selected area.';
      END IF;
    ELSIF v_product.store_id <> v_store_id THEN
      RAISE EXCEPTION 'An order can only contain items from one food business.';
    END IF;

    v_subtotal := v_subtotal + (v_product.price_cents*v_qty);
    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'product_id',v_product.id,'name',v_product.name,'price_cents',v_product.price_cents,
      'quantity',v_qty,'line_total_cents',v_product.price_cents*v_qty
    ));
  END LOOP;

  v_pin_hash := crypt(v_pin,gen_salt('bf',10));
  INSERT INTO public.customer_addresses(user_id,recipient_name,phone,address_line,city,delivery_instructions,latitude,longitude)
  VALUES(v_user_id,v_name,v_phone,trim(p_address_line),trim(p_delivery_area),
    nullif(trim(coalesce(p_delivery_instructions,'')),''),p_latitude,p_longitude)
  RETURNING id INTO v_address_id;

  v_token := gen_random_uuid();
  INSERT INTO public.orders(
    customer_id,store_id,address_id,status,currency,subtotal_cents,delivery_fee_cents,
    service_fee_cents,total_cents,customer_note,guest_name,guest_phone,guest_email,
    guest_access_token,delivery_area,delivery_instructions,delivery_pin_hash,delivery_pin
  ) VALUES (
    v_user_id,v_store_id,v_address_id,'placed','ZAR',v_subtotal,v_delivery_fee,0,
    v_subtotal+v_delivery_fee,nullif(trim(coalesce(p_customer_note,'')),''),
    v_name,v_phone,v_email,v_token,trim(p_delivery_area),
    nullif(trim(coalesce(p_delivery_instructions,'')),''),v_pin_hash,v_pin
  ) RETURNING id,order_number INTO v_order_id,v_order_number;

  FOR v_item IN SELECT value FROM jsonb_array_elements(v_lines)
  LOOP
    INSERT INTO public.order_items(order_id,product_id,product_name_snapshot,unit_price_cents,quantity,line_total_cents)
    VALUES(v_order_id,(v_item->>'product_id')::uuid,v_item->>'name',
      (v_item->>'price_cents')::integer,(v_item->>'quantity')::integer,(v_item->>'line_total_cents')::integer);
    UPDATE public.products SET stock_quantity=stock_quantity-(v_item->>'quantity')::integer
    WHERE id=(v_item->>'product_id')::uuid AND stock_quantity IS NOT NULL;
  END LOOP;

  INSERT INTO public.order_events(order_id,actor_user_id,from_status,to_status,note)
  VALUES(v_order_id,v_user_id,NULL,'placed','Customer placed the order.');

  RETURN jsonb_build_object(
    'order_id',v_order_id,'order_number',v_order_number,'tracking_token',v_token,
    'delivery_pin',v_pin,'status','placed','subtotal_cents',v_subtotal,
    'delivery_fee_cents',v_delivery_fee,'total_cents',v_subtotal+v_delivery_fee
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.place_customer_order_eft(p_customer_name text, p_customer_phone text, p_customer_email text, p_address_line text, p_delivery_area text, p_delivery_instructions text, p_latitude numeric, p_longitude numeric, p_items jsonb, p_customer_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_result jsonb;
  v_order_id uuid;
  v_order_number bigint;
  v_total integer;
BEGIN
  IF public.get_public_eft_bank_details() IS NULL THEN
    RAISE EXCEPTION 'EFT bank details have not been configured yet. Please try again later or contact Dash Express.';
  END IF;

  v_result := public.place_customer_order(
    p_customer_name,p_customer_phone,p_customer_email,p_address_line,
    p_delivery_area,p_delivery_instructions,p_latitude,p_longitude,
    p_items,p_customer_note
  );

  v_order_id := (v_result->>'order_id')::uuid;
  v_order_number := (v_result->>'order_number')::bigint;

  SELECT total_cents INTO v_total
  FROM public.orders
  WHERE id=v_order_id;

  IF v_total IS NULL THEN
    RAISE EXCEPTION 'Could not retrieve the final order total for EFT payment.';
  END IF;

  UPDATE public.orders
  SET payment_method='eft_manual',
      status='pending_payment',
      updated_at=now()
  WHERE id=v_order_id AND status='placed';

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Could not place the order into EFT payment review.';
  END IF;

  UPDATE public.order_events
  SET to_status='pending_payment',
      note='Order submitted. Awaiting EFT payment and administrator verification.'
  WHERE order_id=v_order_id
    AND from_status IS NULL
    AND to_status='placed';

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Could not update the initial order timeline event.';
  END IF;

  INSERT INTO public.payments(
    order_id,provider,provider_reference,status,amount_cents,currency
  ) VALUES (
    v_order_id,'manual_eft','DASH-'||v_order_number,'pending',v_total,'ZAR'
  );

  UPDATE public.order_financial_ledger
  SET payment_provider='manual_eft',
      provider_payment_reference='DASH-'||v_order_number,
      payment_state='pending',
      updated_at=now()
  WHERE order_id=v_order_id;

  RETURN v_result || jsonb_build_object(
    'total_cents',v_total,
    'status','pending_payment',
    'payment_method','eft_manual',
    'payment_reference','DASH-'||v_order_number
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.resolve_delivery_area_fee_id(p_area text)
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT coalesce(
    (
      SELECT daf.id
      FROM public.delivery_area_fees daf
      WHERE lower(regexp_replace(trim(daf.area_name), '[[:space:]]+', ' ', 'g'))=lower(regexp_replace(trim(coalesce(p_area,'')), '[[:space:]]+', ' ', 'g'))
      LIMIT 1
    ),
    (
      SELECT a.delivery_area_fee_id
      FROM public.delivery_area_aliases a
      WHERE a.alias_key=lower(regexp_replace(trim(coalesce(p_area,'')), '[[:space:]]+', ' ', 'g'))
      LIMIT 1
    )
  );
$function$;

CREATE OR REPLACE FUNCTION public.review_merchant_application(p_application_id uuid, p_decision text, p_review_notes text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private'
AS $function$
DECLARE
  v_app public.merchant_applications%ROWTYPE;
  v_merchant_id uuid;
  v_store_id uuid;
  v_slug text;
  v_store_count integer;
BEGIN
  IF NOT private.is_admin() THEN
    RAISE EXCEPTION 'Administrator access required';
  END IF;

  IF p_decision NOT IN ('approved','rejected','under_review') THEN
    RAISE EXCEPTION 'Invalid application decision';
  END IF;

  SELECT * INTO v_app
  FROM public.merchant_applications
  WHERE id = p_application_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Merchant application not found';
  END IF;

  IF v_app.application_status = 'approved' OR v_app.merchant_id IS NOT NULL THEN
    RAISE EXCEPTION 'This application has already been approved';
  END IF;

  IF p_decision = 'approved' THEN
    PERFORM pg_advisory_xact_lock(hashtextextended(v_app.user_id::text, 0));

    SELECT m.id
    INTO v_merchant_id
    FROM public.merchants m
    WHERE m.owner_user_id = v_app.user_id
      AND m.verification_status = 'approved'
    ORDER BY m.created_at
    LIMIT 1
    FOR UPDATE;

    IF v_merchant_id IS NULL THEN
      INSERT INTO public.merchants (
        owner_user_id, legal_name, trading_name, registration_number,
        verification_status, merchant_type, contact_person, contact_email
      ) VALUES (
        v_app.user_id,
        v_app.business_name,
        v_app.business_name,
        CASE WHEN v_app.registration_status = 'registered' THEN v_app.registration_number ELSE NULL END,
        'approved',
        v_app.merchant_type,
        v_app.contact_person,
        v_app.contact_email
      )
      RETURNING id INTO v_merchant_id;
    END IF;

    SELECT count(*)::integer
    INTO v_store_count
    FROM public.stores s
    JOIN public.merchants m ON m.id = s.merchant_id
    WHERE m.owner_user_id = v_app.user_id;

    IF v_store_count >= 3 THEN
      RAISE EXCEPTION 'This merchant account already operates the maximum of three stores';
    END IF;

    v_slug := trim(both '-' from regexp_replace(lower(v_app.business_name), '[^a-z0-9]+', '-', 'g'));
    IF v_slug = '' THEN v_slug := 'dash-store'; END IF;
    v_slug := left(v_slug, 70) || '-' || left(replace(gen_random_uuid()::text, '-', ''), 8);

    INSERT INTO public.stores (
      merchant_id, name, slug, description, category, address, phone,
      is_open, is_published
    ) VALUES (
      v_merchant_id,
      v_app.business_name,
      v_slug,
      v_app.business_description,
      v_app.food_category,
      concat_ws(', ', v_app.street_address, v_app.area, v_app.city),
      v_app.contact_phone,
      false,
      false
    )
    RETURNING id INTO v_store_id;

    IF v_app.opening_time IS NOT NULL AND v_app.closing_time IS NOT NULL THEN
      INSERT INTO public.store_hours (store_id, weekday, opens_at, closes_at, is_closed)
      SELECT v_store_id,
        CASE day_name
          WHEN 'Sunday' THEN 0 WHEN 'Monday' THEN 1 WHEN 'Tuesday' THEN 2
          WHEN 'Wednesday' THEN 3 WHEN 'Thursday' THEN 4 WHEN 'Friday' THEN 5
          WHEN 'Saturday' THEN 6
        END,
        v_app.opening_time, v_app.closing_time, false
      FROM unnest(v_app.operating_days) AS day_name;
    END IF;

    UPDATE public.users SET role = 'merchant_owner'
    WHERE id = v_app.user_id;
  END IF;

  UPDATE public.merchant_applications
  SET application_status = p_decision,
      review_notes = nullif(trim(coalesce(p_review_notes,'')), ''),
      reviewed_by = auth.uid(),
      reviewed_at = now(),
      merchant_id = v_merchant_id,
      store_id = v_store_id,
      updated_at = now()
  WHERE id = p_application_id;

  RETURN p_application_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.save_my_customer_profile(p_full_name text, p_phone text, p_address_line text DEFAULT NULL::text, p_gate_number text DEFAULT NULL::text, p_delivery_area text DEFAULT NULL::text, p_latitude numeric DEFAULT NULL::numeric, p_longitude numeric DEFAULT NULL::numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth', 'private', 'pg_temp'
AS $function$
DECLARE
  v_email text;
  v_name text := trim(coalesce(p_full_name,''));
  v_phone text := trim(coalesce(p_phone,''));
  v_address text := nullif(trim(coalesce(p_address_line,'')),'');
  v_gate text := nullif(trim(coalesce(p_gate_number,'')),'');
  v_area text := nullif(trim(coalesce(p_delivery_area,'')),'');
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sign in required.';
  END IF;
  IF NOT private.is_customer_account(auth.uid()) THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'DASH_CUSTOMER_ACCOUNT_REQUIRED';
  END IF;
  IF length(v_name) NOT BETWEEN 2 AND 120 THEN
    RAISE EXCEPTION 'Enter your full name.';
  END IF;
  IF length(v_phone) NOT BETWEEN 7 AND 30 THEN
    RAISE EXCEPTION 'Enter a valid mobile number.';
  END IF;
  IF v_address IS NOT NULL AND length(v_address) NOT BETWEEN 5 AND 300 THEN
    RAISE EXCEPTION 'Enter a valid street address or delivery location.';
  END IF;
  IF v_gate IS NOT NULL AND length(v_gate)>80 THEN
    RAISE EXCEPTION 'Gate or unit number must be 80 characters or fewer.';
  END IF;
  IF v_area IS NOT NULL AND length(v_area) NOT BETWEEN 2 AND 120 THEN
    RAISE EXCEPTION 'Enter a valid delivery area.';
  END IF;
  IF (v_address IS NULL) <> (v_area IS NULL) THEN
    RAISE EXCEPTION 'Enter both your delivery address and delivery area, or leave both blank.';
  END IF;

  SELECT email INTO v_email FROM auth.users WHERE id=auth.uid();

  INSERT INTO public.customer_profiles(
    user_id,full_name,phone,address_line,gate_number,delivery_area,
    latitude,longitude,updated_at
  ) VALUES (
    auth.uid(),v_name,v_phone,v_address,v_gate,v_area,
    p_latitude,p_longitude,now()
  )
  ON CONFLICT (user_id) DO UPDATE SET
    full_name=EXCLUDED.full_name,
    phone=EXCLUDED.phone,
    address_line=EXCLUDED.address_line,
    gate_number=EXCLUDED.gate_number,
    delivery_area=EXCLUDED.delivery_area,
    latitude=EXCLUDED.latitude,
    longitude=EXCLUDED.longitude,
    updated_at=now();

  RETURN jsonb_build_object(
    'full_name',v_name,'phone',v_phone,'email',v_email,
    'address_line',coalesce(v_address,''),'gate_number',coalesce(v_gate,''),
    'delivery_area',coalesce(v_area,''),'latitude',p_latitude,
    'longitude',p_longitude,'updated_at',now()
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.set_store_delivery_area_from_application()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_area text;
BEGIN
  IF NEW.delivery_area IS NULL OR trim(NEW.delivery_area) = '' THEN
    SELECT ma.area
      INTO v_area
    FROM public.merchants AS m
    JOIN public.merchant_applications AS ma ON ma.user_id = m.owner_user_id
    WHERE m.id = NEW.merchant_id
    ORDER BY ma.reviewed_at DESC NULLS LAST, ma.submitted_at DESC
    LIMIT 1;

    IF v_area IS NOT NULL THEN
      NEW.delivery_area := v_area;
    END IF;
  END IF;

  IF NEW.delivery_area IS NOT NULL THEN
    NEW.delivery_area_key := lower(regexp_replace(trim(NEW.delivery_area), '\s+', ' ', 'g'));
  ELSE
    NEW.delivery_area_key := NULL;
  END IF;

  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.store_can_deliver_to_area(p_store_id uuid, p_area text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.store_service_areas ssa
    JOIN public.delivery_area_fees daf ON daf.id=ssa.delivery_area_fee_id
    JOIN public.stores s ON s.id=ssa.store_id
    JOIN public.merchants m ON m.id=s.merchant_id AND m.verification_status='approved'
    CROSS JOIN LATERAL public.store_delivery_area_eligibility(s.id,daf.id) elig
    WHERE ssa.store_id=p_store_id
      AND daf.id=public.resolve_delivery_area_fee_id(p_area)
      AND daf.is_active=true AND ssa.status='active' AND s.is_published=true
      AND NOT elig.is_excluded
      AND (
        NOT elig.coordinates_configured
        OR elig.is_eligible
      )
  );
$function$;

CREATE OR REPLACE FUNCTION public.store_delivery_area_eligibility(p_store_id uuid, p_delivery_area_fee_id uuid)
 RETURNS TABLE(distance_km numeric, is_excluded boolean, is_eligible boolean, coordinates_configured boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT
    CASE WHEN s.latitude IS NOT NULL AND s.longitude IS NOT NULL
          AND daf.centre_latitude IS NOT NULL AND daf.centre_longitude IS NOT NULL
      THEN public.delivery_area_distance_km(
        s.latitude,s.longitude,daf.centre_latitude,daf.centre_longitude
      ) ELSE NULL END,
    EXISTS (
      SELECT 1 FROM public.store_delivery_area_exclusions x
      WHERE x.store_id=s.id AND x.delivery_area_fee_id=daf.id
    ),
    (
      s.latitude IS NOT NULL AND s.longitude IS NOT NULL
      AND daf.centre_latitude IS NOT NULL AND daf.centre_longitude IS NOT NULL
      AND daf.is_active=true
      AND public.delivery_area_distance_km(
        s.latitude,s.longitude,daf.centre_latitude,daf.centre_longitude
      ) <= s.delivery_radius_km
      AND NOT EXISTS (
        SELECT 1 FROM public.store_delivery_area_exclusions x
        WHERE x.store_id=s.id AND x.delivery_area_fee_id=daf.id
      )
    ),
    (
      s.latitude IS NOT NULL AND s.longitude IS NOT NULL
      AND daf.centre_latitude IS NOT NULL AND daf.centre_longitude IS NOT NULL
    )
  FROM public.stores s
  CROSS JOIN public.delivery_area_fees daf
  WHERE s.id=p_store_id AND daf.id=p_delivery_area_fee_id;
$function$;

-- Preserve the eight pre-existing trigger functions that still use PostgreSQL's default PUBLIC EXECUTE ACL.
GRANT EXECUTE ON FUNCTION private.create_order_financial_ledger() TO PUBLIC;
GRANT EXECUTE ON FUNCTION private.snapshot_order_financial_allocations() TO PUBLIC;
GRANT EXECUTE ON FUNCTION private.update_financial_ledger_on_order_status() TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.enforce_merchant_store_limit() TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.enforce_order_delivery_radius() TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.enforce_store_service_area_radius() TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.handle_new_auth_user() TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.set_store_delivery_area_from_application() TO PUBLIC;

-- Match production's explicit function ACLs; PostgreSQL otherwise grants EXECUTE to PUBLIC by default.
REVOKE ALL ON FUNCTION private.assigned_driver(p_id uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.create_order_refund_request(p_order_id uuid, p_reason text) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.driver_owns_order(p_id uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.is_admin() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.is_customer_account(p_user_id uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.manages_order(p_id uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.owns_driver(p_id uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.owns_merchant(p_id uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.owns_order(p_id uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.owns_product(p_id uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.owns_store(p_id uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.prevent_guest_order_with_registered_email() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.prevent_non_customer_order() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.prevent_non_customer_profile() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.prevent_suspended_merchant_order_updates() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.account_type_available(p_requested_type text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_approve_order_refund(p_refund_id uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_get_delivery_area_notifications() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_get_eft_bank_settings() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_get_financial_settings() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_list_delivery_area_fees() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_list_driver_earnings(p_status text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_list_merchant_settlements() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_list_order_financial_ledger(p_fulfilment_state text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_list_pending_eft_payments() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_list_pending_order_refunds() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_list_staff_accounts() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_list_store_delivery_area_configuration_events(p_store_id uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_list_store_delivery_radius_settings() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_list_store_service_area_events(p_store_id uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_list_store_service_area_requests() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_list_stores_for_review() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_mark_delivery_area_notification_read(p_notification_id uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_mark_driver_earning_paid(p_earning_id uuid, p_payout_reference text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_mark_driver_payout_paid(p_driver_id uuid, p_payout_reference text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_mark_eft_payment_received(p_payment_id uuid, p_bank_statement_reference text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_mark_merchant_payout_paid(p_merchant_id uuid, p_payout_reference text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_mark_order_refund_paid(p_refund_id uuid, p_bank_transfer_reference text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_review_driver_application(p_application_id uuid, p_decision text, p_review_notes text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_review_store(p_store_id uuid, p_decision text, p_review_notes text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_review_store_service_area(p_store_id uuid, p_delivery_area_fee_id uuid, p_decision text, p_reason text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_save_delivery_area_alias(p_delivery_area_fee_id uuid, p_alias_name text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_save_delivery_area_fee(p_area_name text, p_fee_cents integer, p_is_active boolean) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_set_staff_account_status(p_user_id uuid, p_is_active boolean, p_reason text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_set_store_delivery_area_exclusion(p_store_id uuid, p_delivery_area_fee_id uuid, p_excluded boolean, p_reason text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_update_delivery_area_centre(p_delivery_area_fee_id uuid, p_latitude numeric, p_longitude numeric) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_update_eft_bank_settings(p_account_holder text, p_bank_name text, p_account_number text, p_account_type text, p_branch_code text, p_payment_instructions text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_update_financial_settings(p_service_fee_basis_points integer, p_driver_earning_cents integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_update_store_delivery_radius(p_store_id uuid, p_radius_km integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_update_store_location(p_store_id uuid, p_latitude numeric, p_longitude numeric, p_reason text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.cancel_customer_order(p_tracking_token uuid, p_reason text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.delivery_area_distance_km(p_latitude_a numeric, p_longitude_a numeric, p_latitude_b numeric, p_longitude_b numeric) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.driver_accept_delivery(p_order_id uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.driver_get_workspace() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.driver_set_availability(p_is_available boolean) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.driver_update_delivery_status(p_order_id uuid, p_new_status text, p_note text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.driver_verify_delivery_pin(p_order_id uuid, p_pin text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.enforce_account_type_exclusivity() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_checkout_fee_quote(p_area text, p_subtotal_cents integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_customer_order_status(p_tracking_token uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_daily_best_sellers(p_delivery_area_key text, p_limit integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_delivery_fee_for_area(p_area text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_my_customer_notifications() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_my_customer_orders() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_my_customer_profile() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_public_eft_bank_details() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_store_service_area_availability(p_area text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.is_customer_account() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.merchant_get_notifications() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.merchant_get_orders() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.merchant_get_store_orders(p_store_id uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.merchant_get_store_service_areas(p_store_id uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.merchant_is_approved(p_merchant_id uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.merchant_mark_notification_read(p_notification_id uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.merchant_owns_store(p_store_id uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.merchant_request_service_area(p_store_id uuid, p_delivery_area_fee_id uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.merchant_suspend_service_area(p_store_id uuid, p_delivery_area_fee_id uuid, p_reason text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.merchant_update_order_status(p_order_id uuid, p_new_status text, p_note text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.merchant_update_store_location(p_store_id uuid, p_latitude numeric, p_longitude numeric) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.place_customer_order(p_customer_name text, p_customer_phone text, p_customer_email text, p_address_line text, p_delivery_area text, p_delivery_instructions text, p_latitude numeric, p_longitude numeric, p_items jsonb, p_customer_note text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.place_customer_order_eft(p_customer_name text, p_customer_phone text, p_customer_email text, p_address_line text, p_delivery_area text, p_delivery_instructions text, p_latitude numeric, p_longitude numeric, p_items jsonb, p_customer_note text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.resolve_delivery_area_fee_id(p_area text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.review_merchant_application(p_application_id uuid, p_decision text, p_review_notes text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.save_my_customer_profile(p_full_name text, p_phone text, p_address_line text, p_gate_number text, p_delivery_area text, p_latitude numeric, p_longitude numeric) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.store_can_deliver_to_area(p_store_id uuid, p_area text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.store_delivery_area_eligibility(p_store_id uuid, p_delivery_area_fee_id uuid) FROM PUBLIC;


CREATE TRIGGER prevent_non_customer_profile BEFORE INSERT OR UPDATE OF user_id ON customer_profiles FOR EACH ROW EXECUTE FUNCTION private.prevent_non_customer_profile();

CREATE TRIGGER enforce_driver_merchant_exclusivity BEFORE INSERT OR UPDATE OF user_id ON driver_applications FOR EACH ROW EXECUTE FUNCTION enforce_account_type_exclusivity();

CREATE TRIGGER enforce_merchant_driver_exclusivity BEFORE INSERT OR UPDATE OF user_id ON merchant_applications FOR EACH ROW EXECUTE FUNCTION enforce_account_type_exclusivity();

CREATE TRIGGER orders_create_financial_ledger AFTER INSERT ON orders FOR EACH ROW EXECUTE FUNCTION private.create_order_financial_ledger();

CREATE TRIGGER orders_snapshot_financial_allocations BEFORE INSERT ON orders FOR EACH ROW EXECUTE FUNCTION private.snapshot_order_financial_allocations();

CREATE TRIGGER orders_update_financial_ledger_on_status AFTER UPDATE OF status ON orders FOR EACH ROW EXECUTE FUNCTION private.update_financial_ledger_on_order_status();

CREATE TRIGGER prevent_guest_order_with_registered_email BEFORE INSERT OR UPDATE OF customer_id, guest_email ON orders FOR EACH ROW EXECUTE FUNCTION private.prevent_guest_order_with_registered_email();

CREATE TRIGGER prevent_non_customer_order BEFORE INSERT OR UPDATE OF customer_id ON orders FOR EACH ROW EXECUTE FUNCTION private.prevent_non_customer_order();

CREATE TRIGGER prevent_suspended_merchant_order_updates BEFORE UPDATE OF status ON orders FOR EACH ROW EXECUTE FUNCTION private.prevent_suspended_merchant_order_updates();

CREATE TRIGGER trg_enforce_order_delivery_radius BEFORE INSERT ON orders FOR EACH ROW EXECUTE FUNCTION enforce_order_delivery_radius();

CREATE TRIGGER trg_enforce_store_service_area_radius BEFORE INSERT OR UPDATE OF status ON store_service_areas FOR EACH ROW EXECUTE FUNCTION enforce_store_service_area_radius();

CREATE TRIGGER stores_enforce_merchant_store_limit BEFORE INSERT ON stores FOR EACH ROW EXECUTE FUNCTION enforce_merchant_store_limit();

CREATE TRIGGER stores_set_delivery_area BEFORE INSERT OR UPDATE OF merchant_id, delivery_area ON stores FOR EACH ROW EXECUTE FUNCTION set_store_delivery_area_from_application();

CREATE TRIGGER enforce_user_role_exclusivity BEFORE UPDATE OF role ON users FOR EACH ROW EXECUTE FUNCTION enforce_account_type_exclusivity();

CREATE TRIGGER on_auth_user_created AFTER INSERT ON auth.users FOR EACH ROW EXECUTE FUNCTION handle_new_auth_user();

CREATE POLICY admin_all ON public.commissions AS PERMISSIVE FOR ALL TO authenticated USING (( SELECT private.is_admin() AS is_admin)) WITH CHECK (( SELECT private.is_admin() AS is_admin));

CREATE POLICY commission_merchant_read ON public.commissions AS PERMISSIVE FOR SELECT TO authenticated USING (private.owns_merchant(merchant_id));

CREATE POLICY address_owner_access ON public.customer_addresses AS PERMISSIVE FOR ALL TO authenticated USING ((user_id = ( SELECT auth.uid() AS uid))) WITH CHECK ((user_id = ( SELECT auth.uid() AS uid)));

CREATE POLICY admin_all ON public.customer_addresses AS PERMISSIVE FOR ALL TO authenticated USING (( SELECT private.is_admin() AS is_admin)) WITH CHECK (( SELECT private.is_admin() AS is_admin));

CREATE POLICY admin_all ON public.deliveries AS PERMISSIVE FOR ALL TO authenticated USING (( SELECT private.is_admin() AS is_admin)) WITH CHECK (( SELECT private.is_admin() AS is_admin));

CREATE POLICY delivery_participant_read ON public.deliveries AS PERMISSIVE FOR SELECT TO authenticated USING ((private.owns_order(order_id) OR private.manages_order(order_id) OR private.assigned_driver(id)));

CREATE POLICY driver_application_admin_access ON public.driver_applications AS PERMISSIVE FOR ALL TO authenticated USING (( SELECT private.is_admin() AS is_admin)) WITH CHECK (( SELECT private.is_admin() AS is_admin));

CREATE POLICY driver_application_owner_insert ON public.driver_applications AS PERMISSIVE FOR INSERT TO authenticated WITH CHECK (((user_id = ( SELECT auth.uid() AS uid)) AND (application_status = 'pending'::text) AND (reviewed_by IS NULL) AND (reviewed_at IS NULL)));

CREATE POLICY driver_application_owner_read ON public.driver_applications AS PERMISSIVE FOR SELECT TO authenticated USING ((user_id = ( SELECT auth.uid() AS uid)));

CREATE POLICY driver_application_owner_update ON public.driver_applications AS PERMISSIVE FOR UPDATE TO authenticated USING (((user_id = ( SELECT auth.uid() AS uid)) AND (application_status = 'pending'::text))) WITH CHECK (((user_id = ( SELECT auth.uid() AS uid)) AND (application_status = 'pending'::text)));

CREATE POLICY driver_applications_admin_read ON public.driver_applications AS PERMISSIVE FOR SELECT TO authenticated USING (private.is_admin());

CREATE POLICY driver_applications_insert_own ON public.driver_applications AS PERMISSIVE FOR INSERT TO authenticated WITH CHECK (((user_id = auth.uid()) AND (application_status = 'pending'::text)));

CREATE POLICY driver_applications_read_own ON public.driver_applications AS PERMISSIVE FOR SELECT TO authenticated USING ((user_id = auth.uid()));

CREATE POLICY driver_document_admin_access ON public.driver_documents AS PERMISSIVE FOR ALL TO authenticated USING (( SELECT private.is_admin() AS is_admin)) WITH CHECK (( SELECT private.is_admin() AS is_admin));

CREATE POLICY driver_document_owner_insert ON public.driver_documents AS PERMISSIVE FOR INSERT TO authenticated WITH CHECK (((review_status = 'pending'::text) AND (reviewed_by IS NULL) AND (reviewed_at IS NULL) AND (storage_object_path ~~ (((( SELECT (auth.uid())::text AS uid) || '/'::text) || (application_id)::text) || '/%'::text)) AND (EXISTS ( SELECT 1
   FROM driver_applications a
  WHERE ((a.id = driver_documents.application_id) AND (a.user_id = ( SELECT auth.uid() AS uid)) AND (a.application_status = 'pending'::text))))));

CREATE POLICY driver_document_owner_read ON public.driver_documents AS PERMISSIVE FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM driver_applications a
  WHERE ((a.id = driver_documents.application_id) AND (a.user_id = ( SELECT auth.uid() AS uid))))));

CREATE POLICY admin_all ON public.drivers AS PERMISSIVE FOR ALL TO authenticated USING (( SELECT private.is_admin() AS is_admin)) WITH CHECK (( SELECT private.is_admin() AS is_admin));

CREATE POLICY driver_availability_update ON public.drivers AS PERMISSIVE FOR UPDATE TO authenticated USING (((user_id = ( SELECT auth.uid() AS uid)) AND (verification_status = 'approved'::text))) WITH CHECK (((user_id = ( SELECT auth.uid() AS uid)) AND (verification_status = 'approved'::text)));

CREATE POLICY driver_owner_read ON public.drivers AS PERMISSIVE FOR SELECT TO authenticated USING ((user_id = ( SELECT auth.uid() AS uid)));

CREATE POLICY "Applicants and admins can view merchant applications" ON public.merchant_applications AS PERMISSIVE FOR SELECT TO authenticated USING (((user_id = auth.uid()) OR private.is_admin()));

CREATE POLICY "Applicants can submit own merchant application" ON public.merchant_applications AS PERMISSIVE FOR INSERT TO authenticated WITH CHECK (((user_id = auth.uid()) AND (application_status = 'pending'::text) AND (reviewed_by IS NULL) AND (reviewed_at IS NULL) AND (merchant_id IS NULL) AND (store_id IS NULL)));

CREATE POLICY "Merchant owners can view their merchant record" ON public.merchants AS PERMISSIVE FOR SELECT TO authenticated USING ((owner_user_id = auth.uid()));

CREATE POLICY admin_all ON public.merchants AS PERMISSIVE FOR ALL TO authenticated USING (( SELECT private.is_admin() AS is_admin)) WITH CHECK (( SELECT private.is_admin() AS is_admin));

CREATE POLICY merchant_owner_insert ON public.merchants AS PERMISSIVE FOR INSERT TO authenticated WITH CHECK (((owner_user_id = ( SELECT auth.uid() AS uid)) AND (verification_status = 'pending'::text)));

CREATE POLICY merchant_owner_read ON public.merchants AS PERMISSIVE FOR SELECT TO authenticated USING ((owner_user_id = ( SELECT auth.uid() AS uid)));

CREATE POLICY merchant_owner_update ON public.merchants AS PERMISSIVE FOR UPDATE TO authenticated USING ((owner_user_id = ( SELECT auth.uid() AS uid))) WITH CHECK ((owner_user_id = ( SELECT auth.uid() AS uid)));

CREATE POLICY admin_all ON public.order_events AS PERMISSIVE FOR ALL TO authenticated USING (( SELECT private.is_admin() AS is_admin)) WITH CHECK (( SELECT private.is_admin() AS is_admin));

CREATE POLICY event_participant_read ON public.order_events AS PERMISSIVE FOR SELECT TO authenticated USING ((private.owns_order(order_id) OR private.manages_order(order_id) OR private.driver_owns_order(order_id)));

CREATE POLICY admin_all ON public.order_items AS PERMISSIVE FOR ALL TO authenticated USING (( SELECT private.is_admin() AS is_admin)) WITH CHECK (( SELECT private.is_admin() AS is_admin));

CREATE POLICY order_item_participant_read ON public.order_items AS PERMISSIVE FOR SELECT TO authenticated USING ((private.owns_order(order_id) OR private.manages_order(order_id)));

CREATE POLICY admin_all ON public.orders AS PERMISSIVE FOR ALL TO authenticated USING (( SELECT private.is_admin() AS is_admin)) WITH CHECK (( SELECT private.is_admin() AS is_admin));

CREATE POLICY order_participant_read ON public.orders AS PERMISSIVE FOR SELECT TO authenticated USING (((customer_id = ( SELECT auth.uid() AS uid)) OR private.manages_order(id)));

CREATE POLICY admin_all ON public.payments AS PERMISSIVE FOR ALL TO authenticated USING (( SELECT private.is_admin() AS is_admin)) WITH CHECK (( SELECT private.is_admin() AS is_admin));

CREATE POLICY admin_all ON public.payouts AS PERMISSIVE FOR ALL TO authenticated USING (( SELECT private.is_admin() AS is_admin)) WITH CHECK (( SELECT private.is_admin() AS is_admin));

CREATE POLICY payout_owner_read ON public.payouts AS PERMISSIVE FOR SELECT TO authenticated USING ((((merchant_id IS NOT NULL) AND private.owns_merchant(merchant_id)) OR ((driver_id IS NOT NULL) AND private.owns_driver(driver_id))));

CREATE POLICY "Public can view product categories" ON public.product_categories AS PERMISSIVE FOR SELECT TO anon, authenticated USING (true);

CREATE POLICY admin_all ON public.product_categories AS PERMISSIVE FOR ALL TO authenticated USING (( SELECT private.is_admin() AS is_admin)) WITH CHECK (( SELECT private.is_admin() AS is_admin));

CREATE POLICY categories_public_read ON public.product_categories AS PERMISSIVE FOR SELECT TO anon, authenticated USING (true);

CREATE POLICY admin_all ON public.product_options AS PERMISSIVE FOR ALL TO authenticated USING (( SELECT private.is_admin() AS is_admin)) WITH CHECK (( SELECT private.is_admin() AS is_admin));

CREATE POLICY options_owner_access ON public.product_options AS PERMISSIVE FOR ALL TO authenticated USING (private.owns_product(product_id)) WITH CHECK (private.owns_product(product_id));

CREATE POLICY options_public_read ON public.product_options AS PERMISSIVE FOR SELECT TO anon, authenticated USING ((EXISTS ( SELECT 1
   FROM (products p
     JOIN stores s ON ((s.id = p.store_id)))
  WHERE ((p.id = product_options.product_id) AND (p.is_available = true) AND (s.is_published = true)))));

CREATE POLICY "Merchant owners can add products to their stores" ON public.products AS PERMISSIVE FOR INSERT TO authenticated WITH CHECK (merchant_owns_store(store_id));

CREATE POLICY "Merchant owners can delete their products" ON public.products AS PERMISSIVE FOR DELETE TO authenticated USING (merchant_owns_store(store_id));

CREATE POLICY "Merchant owners can update their products" ON public.products AS PERMISSIVE FOR UPDATE TO authenticated USING (merchant_owns_store(store_id)) WITH CHECK (merchant_owns_store(store_id));

CREATE POLICY "Merchant owners can view their products" ON public.products AS PERMISSIVE FOR SELECT TO authenticated USING (merchant_owns_store(store_id));

CREATE POLICY "Public can view available products in published stores" ON public.products AS PERMISSIVE FOR SELECT TO anon, authenticated USING (((is_available = true) AND (EXISTS ( SELECT 1
   FROM stores s
  WHERE ((s.id = products.store_id) AND (s.is_published = true) AND merchant_is_approved(s.merchant_id))))));

CREATE POLICY admin_all ON public.products AS PERMISSIVE FOR ALL TO authenticated USING (( SELECT private.is_admin() AS is_admin)) WITH CHECK (( SELECT private.is_admin() AS is_admin));

CREATE POLICY product_owner_delete ON public.products AS PERMISSIVE FOR DELETE TO authenticated USING (private.owns_store(store_id));

CREATE POLICY product_owner_insert ON public.products AS PERMISSIVE FOR INSERT TO authenticated WITH CHECK (private.owns_store(store_id));

CREATE POLICY product_owner_read ON public.products AS PERMISSIVE FOR SELECT TO authenticated USING (private.owns_store(store_id));

CREATE POLICY product_owner_update ON public.products AS PERMISSIVE FOR UPDATE TO authenticated USING (private.owns_store(store_id)) WITH CHECK (private.owns_store(store_id));

CREATE POLICY product_public_read ON public.products AS PERMISSIVE FOR SELECT TO anon, authenticated USING (((is_available = true) AND (EXISTS ( SELECT 1
   FROM stores s
  WHERE ((s.id = products.store_id) AND (s.is_published = true))))));

CREATE POLICY admin_all ON public.service_areas AS PERMISSIVE FOR ALL TO authenticated USING (( SELECT private.is_admin() AS is_admin)) WITH CHECK (( SELECT private.is_admin() AS is_admin));

CREATE POLICY admin_all ON public.store_hours AS PERMISSIVE FOR ALL TO authenticated USING (( SELECT private.is_admin() AS is_admin)) WITH CHECK (( SELECT private.is_admin() AS is_admin));

CREATE POLICY hours_owner_access ON public.store_hours AS PERMISSIVE FOR ALL TO authenticated USING (private.owns_store(store_id)) WITH CHECK (private.owns_store(store_id));

CREATE POLICY hours_public_read ON public.store_hours AS PERMISSIVE FOR SELECT TO anon, authenticated USING ((EXISTS ( SELECT 1
   FROM stores s
  WHERE ((s.id = store_hours.store_id) AND (s.is_published = true)))));

CREATE POLICY "Merchant owners can update their store details" ON public.stores AS PERMISSIVE FOR UPDATE TO authenticated USING (merchant_owns_store(id)) WITH CHECK (merchant_owns_store(id));

CREATE POLICY "Merchant owners can view their stores" ON public.stores AS PERMISSIVE FOR SELECT TO authenticated USING (merchant_owns_store(id));

CREATE POLICY "Public can view published approved stores" ON public.stores AS PERMISSIVE FOR SELECT TO anon, authenticated USING (((is_published = true) AND merchant_is_approved(merchant_id)));

CREATE POLICY admin_all ON public.stores AS PERMISSIVE FOR ALL TO authenticated USING (( SELECT private.is_admin() AS is_admin)) WITH CHECK (( SELECT private.is_admin() AS is_admin));

CREATE POLICY store_owner_insert ON public.stores AS PERMISSIVE FOR INSERT TO authenticated WITH CHECK (private.owns_merchant(merchant_id));

CREATE POLICY store_owner_read ON public.stores AS PERMISSIVE FOR SELECT TO authenticated USING (private.owns_store(id));

CREATE POLICY store_owner_update ON public.stores AS PERMISSIVE FOR UPDATE TO authenticated USING (private.owns_store(id)) WITH CHECK (private.owns_store(id));

CREATE POLICY store_public_read ON public.stores AS PERMISSIVE FOR SELECT TO anon, authenticated USING ((is_published = true));

CREATE POLICY "Users can read own profile" ON public.users AS PERMISSIVE FOR SELECT TO authenticated USING ((id = ( SELECT auth.uid() AS uid)));

CREATE POLICY "Users can update own profile" ON public.users AS PERMISSIVE FOR UPDATE TO authenticated USING ((id = ( SELECT auth.uid() AS uid))) WITH CHECK ((id = ( SELECT auth.uid() AS uid)));

CREATE POLICY admin_all ON public.users AS PERMISSIVE FOR ALL TO authenticated USING (( SELECT private.is_admin() AS is_admin)) WITH CHECK (( SELECT private.is_admin() AS is_admin));

CREATE POLICY "Applicants and admins view driver documents" ON storage.objects AS PERMISSIVE FOR SELECT TO authenticated USING (((bucket_id = 'driver-documents'::text) AND (( SELECT private.is_admin() AS is_admin) OR (EXISTS ( SELECT 1
   FROM driver_applications a
  WHERE (((a.id)::text = (storage.foldername(objects.name))[2]) AND (a.user_id = ( SELECT auth.uid() AS uid))))))));

CREATE POLICY "Applicants upload own driver documents" ON storage.objects AS PERMISSIVE FOR INSERT TO authenticated WITH CHECK (((bucket_id = 'driver-documents'::text) AND ((storage.foldername(name))[1] = (( SELECT auth.uid() AS uid))::text) AND (EXISTS ( SELECT 1
   FROM driver_applications a
  WHERE (((a.id)::text = (storage.foldername(objects.name))[2]) AND (a.user_id = ( SELECT auth.uid() AS uid)) AND (a.application_status = 'pending'::text))))));

CREATE POLICY "Merchant owners can delete product images" ON storage.objects AS PERMISSIVE FOR DELETE TO authenticated USING (((bucket_id = 'merchant-product-images'::text) AND ((storage.foldername(name))[1] = (auth.uid())::text) AND merchant_owns_store(((storage.foldername(name))[2])::uuid)));

CREATE POLICY "Merchant owners can update product images" ON storage.objects AS PERMISSIVE FOR UPDATE TO authenticated USING (((bucket_id = 'merchant-product-images'::text) AND ((storage.foldername(name))[1] = (auth.uid())::text) AND merchant_owns_store(((storage.foldername(name))[2])::uuid))) WITH CHECK (((bucket_id = 'merchant-product-images'::text) AND ((storage.foldername(name))[1] = (auth.uid())::text) AND merchant_owns_store(((storage.foldername(name))[2])::uuid)));

CREATE POLICY "Merchant owners can upload product images" ON storage.objects AS PERMISSIVE FOR INSERT TO authenticated WITH CHECK (((bucket_id = 'merchant-product-images'::text) AND ((storage.foldername(name))[1] = (auth.uid())::text) AND merchant_owns_store(((storage.foldername(name))[2])::uuid)));

CREATE POLICY "Public can view merchant product images" ON storage.objects AS PERMISSIVE FOR SELECT TO anon, authenticated USING ((bucket_id = 'merchant-product-images'::text));

ALTER TABLE public.commissions ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.customer_addresses ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.customer_profiles ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.deliveries ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.delivery_area_admin_notification_reads ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.delivery_area_admin_notifications ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.delivery_area_aliases ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.delivery_area_fees ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.driver_applications ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.driver_documents ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.driver_earnings ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.drivers ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.eft_bank_settings ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.merchant_applications ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.merchant_notifications ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.merchant_payout_items ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.merchant_payouts ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.merchants ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.order_events ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.order_financial_ledger ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.order_items ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.order_refunds ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.orders ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.payments ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.payouts ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.platform_financial_settings ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.product_categories ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.product_options ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.products ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.service_areas ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.staff_account_status_events ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.store_delivery_area_configuration_events ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.store_delivery_area_exclusions ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.store_hours ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.store_service_area_events ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.store_service_areas ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.stores ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.users ENABLE ROW LEVEL SECURITY;

COMMENT ON TABLE public.staff_account_status_events IS 'Audit history of administrator suspension and reactivation decisions for merchant and driver accounts.';

COMMENT ON TABLE public.merchant_applications IS 'Private merchant applications. Approved stores remain unpublished until separately checked and published by an administrator.';

COMMENT ON TABLE public.order_financial_ledger IS 'Per-order expected marketplace allocations. This ledger does not move or confirm money.';

COMMENT ON TABLE public.eft_bank_settings IS 'Administrator-managed EFT beneficiary details displayed to customers for manual bank transfers.';

COMMENT ON TABLE public.merchant_payout_items IS 'Completed order food-subtotal allocations included in each merchant payout.';

COMMENT ON TABLE public.merchant_payouts IS 'Manual merchant transfer records. A record means an administrator marked a transfer as made; it does not verify bank settlement.';

COMMENT ON TABLE public.order_refunds IS 'Manual EFT refund requests with separate pending, approved and refunded states. Refund amount excludes the fixed Dash Express service fee.';

COMMENT ON COLUMN public.stores.delivery_area IS 'Customer-facing delivery area copied from the merchant application.';

COMMENT ON COLUMN public.stores.delivery_area_key IS 'Normalised delivery area used for case-insensitive marketplace filtering.';

COMMENT ON COLUMN public.stores.publication_review_status IS 'Administrator review status for the store listing, separate from merchant approval.';

COMMENT ON COLUMN public.orders.delivery_pin IS 'Six-digit customer delivery PIN. Exposed to customers only after a driver accepts the delivery and until delivery is completed.';

COMMENT ON COLUMN public.orders.service_fee_rate_basis_points IS 'Legacy percentage field. New orders use a fixed R10.00 service fee.';

COMMENT ON COLUMN public.orders.driver_earning_cents_snapshot IS 'Driver payment tariff snapshotted when the order is created. Default R20.00.';

COMMENT ON COLUMN public.payments.bank_statement_reference IS 'Reference entered by an administrator after independently verifying cleared funds in the bank account.';

COMMENT ON FUNCTION public.enforce_account_type_exclusivity() IS 'Prevents a user account from applying for or holding both merchant and driver account types.';

COMMENT ON FUNCTION public.get_customer_order_status(p_tracking_token uuid) IS 'Returns order status, items, delivery PIN and chronological status events to a holder of the order tracking token.';

COMMENT ON FUNCTION public.cancel_customer_order(p_tracking_token uuid, p_reason text) IS 'Cancels unpaid pending EFT orders immediately. For paid placed orders, permits a customer cancellation request only 15 minutes after orders.created_at, provided the merchant has not accepted the order.';

COMMENT ON FUNCTION public.get_daily_best_sellers(p_delivery_area_key text, p_limit integer) IS 'Returns product IDs and units ordered today in Africa/Johannesburg for published, open stores in the selected delivery area. Excludes cancelled and failed orders.';

COMMENT ON FUNCTION public.enforce_merchant_store_limit() IS 'Enforces a maximum of three stores across all merchant records owned by the same user.';

COMMENT ON FUNCTION private.create_order_refund_request(p_order_id uuid, p_reason text) IS 'Creates a manual EFT refund request for food subtotal plus delivery fee only. The fixed Dash Express service fee is non-refundable.';

ALTER SEQUENCE public.orders_order_number_seq OWNED BY public.orders.order_number;

GRANT SELECT ON TABLE public.commissions TO authenticated;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.commissions TO service_role;

GRANT DELETE, INSERT, SELECT, UPDATE ON TABLE public.customer_addresses TO authenticated;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.customer_addresses TO service_role;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.customer_profiles TO service_role;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.deliveries TO service_role;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.delivery_area_admin_notification_reads TO service_role;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.delivery_area_admin_notifications TO service_role;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.delivery_area_aliases TO service_role;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.delivery_area_fees TO service_role;

GRANT SELECT ON TABLE public.driver_applications TO authenticated;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.driver_applications TO service_role;

GRANT SELECT ON TABLE public.driver_documents TO authenticated;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.driver_documents TO service_role;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.driver_earnings TO service_role;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.drivers TO service_role;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.eft_bank_settings TO service_role;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.merchant_applications TO anon;

GRANT INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE ON TABLE public.merchant_applications TO authenticated;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.merchant_applications TO service_role;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.merchant_notifications TO service_role;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.merchant_payout_items TO service_role;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.merchant_payouts TO service_role;

GRANT SELECT ON TABLE public.merchants TO authenticated;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.merchants TO service_role;

GRANT SELECT ON TABLE public.order_events TO authenticated;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.order_events TO service_role;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.order_financial_ledger TO service_role;

GRANT SELECT ON TABLE public.order_items TO authenticated;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.order_items TO service_role;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.order_refunds TO service_role;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.orders TO service_role;

GRANT SELECT ON TABLE public.payments TO authenticated;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.payments TO service_role;

GRANT SELECT ON TABLE public.payouts TO authenticated;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.payouts TO service_role;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.platform_financial_settings TO anon;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.platform_financial_settings TO authenticated;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.platform_financial_settings TO service_role;

GRANT SELECT ON TABLE public.product_categories TO anon;

GRANT SELECT ON TABLE public.product_categories TO authenticated;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.product_categories TO service_role;

GRANT SELECT ON TABLE public.product_options TO anon;

GRANT DELETE, INSERT, SELECT, UPDATE ON TABLE public.product_options TO authenticated;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.product_options TO service_role;

GRANT SELECT ON TABLE public.products TO anon;

GRANT DELETE, INSERT, SELECT, UPDATE ON TABLE public.products TO authenticated;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.products TO service_role;

GRANT SELECT ON TABLE public.service_areas TO anon;

GRANT SELECT ON TABLE public.service_areas TO authenticated;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.service_areas TO service_role;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.staff_account_status_events TO service_role;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.store_delivery_area_configuration_events TO service_role;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.store_delivery_area_exclusions TO service_role;

GRANT SELECT ON TABLE public.store_hours TO anon;

GRANT DELETE, INSERT, SELECT, UPDATE ON TABLE public.store_hours TO authenticated;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.store_hours TO service_role;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.store_service_area_events TO service_role;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.store_service_areas TO service_role;

GRANT SELECT ON TABLE public.stores TO anon;

GRANT SELECT ON TABLE public.stores TO authenticated;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE public.stores TO service_role;

GRANT SELECT ON TABLE public.users TO authenticated;

GRANT MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE ON TABLE public.users TO service_role;

GRANT EXECUTE ON FUNCTION private.assigned_driver(p_id uuid) TO authenticated;

GRANT EXECUTE ON FUNCTION private.driver_owns_order(p_id uuid) TO authenticated;

GRANT EXECUTE ON FUNCTION private.is_admin() TO authenticated;

GRANT EXECUTE ON FUNCTION private.manages_order(p_id uuid) TO authenticated;

GRANT EXECUTE ON FUNCTION private.owns_driver(p_id uuid) TO authenticated;

GRANT EXECUTE ON FUNCTION private.owns_merchant(p_id uuid) TO authenticated;

GRANT EXECUTE ON FUNCTION private.owns_order(p_id uuid) TO authenticated;

GRANT EXECUTE ON FUNCTION private.owns_product(p_id uuid) TO authenticated;

GRANT EXECUTE ON FUNCTION private.owns_store(p_id uuid) TO authenticated;

GRANT EXECUTE ON FUNCTION public.account_type_available(p_requested_type text) TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_approve_order_refund(p_refund_id uuid) TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_get_delivery_area_notifications() TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_get_eft_bank_settings() TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_get_financial_settings() TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_list_delivery_area_fees() TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_list_driver_earnings(p_status text) TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_list_merchant_settlements() TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_list_order_financial_ledger(p_fulfilment_state text) TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_list_pending_eft_payments() TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_list_pending_order_refunds() TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_list_staff_accounts() TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_list_store_delivery_area_configuration_events(p_store_id uuid) TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_list_store_delivery_radius_settings() TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_list_store_service_area_events(p_store_id uuid) TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_list_store_service_area_requests() TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_list_stores_for_review() TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_mark_delivery_area_notification_read(p_notification_id uuid) TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_mark_driver_earning_paid(p_earning_id uuid, p_payout_reference text) TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_mark_driver_payout_paid(p_driver_id uuid, p_payout_reference text) TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_mark_eft_payment_received(p_payment_id uuid, p_bank_statement_reference text) TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_mark_merchant_payout_paid(p_merchant_id uuid, p_payout_reference text) TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_mark_order_refund_paid(p_refund_id uuid, p_bank_transfer_reference text) TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_review_driver_application(p_application_id uuid, p_decision text, p_review_notes text) TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_review_store(p_store_id uuid, p_decision text, p_review_notes text) TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_review_store_service_area(p_store_id uuid, p_delivery_area_fee_id uuid, p_decision text, p_reason text) TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_save_delivery_area_alias(p_delivery_area_fee_id uuid, p_alias_name text) TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_save_delivery_area_fee(p_area_name text, p_fee_cents integer, p_is_active boolean) TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_set_staff_account_status(p_user_id uuid, p_is_active boolean, p_reason text) TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_set_store_delivery_area_exclusion(p_store_id uuid, p_delivery_area_fee_id uuid, p_excluded boolean, p_reason text) TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_update_delivery_area_centre(p_delivery_area_fee_id uuid, p_latitude numeric, p_longitude numeric) TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_update_eft_bank_settings(p_account_holder text, p_bank_name text, p_account_number text, p_account_type text, p_branch_code text, p_payment_instructions text) TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_update_financial_settings(p_service_fee_basis_points integer, p_driver_earning_cents integer) TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_update_store_delivery_radius(p_store_id uuid, p_radius_km integer) TO authenticated;

GRANT EXECUTE ON FUNCTION public.admin_update_store_location(p_store_id uuid, p_latitude numeric, p_longitude numeric, p_reason text) TO authenticated;

GRANT EXECUTE ON FUNCTION public.cancel_customer_order(p_tracking_token uuid, p_reason text) TO anon;

GRANT EXECUTE ON FUNCTION public.cancel_customer_order(p_tracking_token uuid, p_reason text) TO authenticated;

GRANT EXECUTE ON FUNCTION public.driver_accept_delivery(p_order_id uuid) TO authenticated;

GRANT EXECUTE ON FUNCTION public.driver_get_workspace() TO authenticated;

GRANT EXECUTE ON FUNCTION public.driver_set_availability(p_is_available boolean) TO authenticated;

GRANT EXECUTE ON FUNCTION public.driver_update_delivery_status(p_order_id uuid, p_new_status text, p_note text) TO authenticated;

GRANT EXECUTE ON FUNCTION public.driver_verify_delivery_pin(p_order_id uuid, p_pin text) TO authenticated;

GRANT EXECUTE ON FUNCTION public.get_checkout_fee_quote(p_area text, p_subtotal_cents integer) TO anon;

GRANT EXECUTE ON FUNCTION public.get_checkout_fee_quote(p_area text, p_subtotal_cents integer) TO authenticated;

GRANT EXECUTE ON FUNCTION public.get_customer_order_status(p_tracking_token uuid) TO anon;

GRANT EXECUTE ON FUNCTION public.get_customer_order_status(p_tracking_token uuid) TO authenticated;

GRANT EXECUTE ON FUNCTION public.get_daily_best_sellers(p_delivery_area_key text, p_limit integer) TO anon;

GRANT EXECUTE ON FUNCTION public.get_daily_best_sellers(p_delivery_area_key text, p_limit integer) TO authenticated;

GRANT EXECUTE ON FUNCTION public.get_delivery_fee_for_area(p_area text) TO anon;

GRANT EXECUTE ON FUNCTION public.get_delivery_fee_for_area(p_area text) TO authenticated;

GRANT EXECUTE ON FUNCTION public.get_my_customer_notifications() TO authenticated;

GRANT EXECUTE ON FUNCTION public.get_my_customer_orders() TO authenticated;

GRANT EXECUTE ON FUNCTION public.get_my_customer_profile() TO authenticated;

GRANT EXECUTE ON FUNCTION public.get_public_eft_bank_details() TO anon;

GRANT EXECUTE ON FUNCTION public.get_public_eft_bank_details() TO authenticated;

GRANT EXECUTE ON FUNCTION public.get_store_service_area_availability(p_area text) TO anon;

GRANT EXECUTE ON FUNCTION public.get_store_service_area_availability(p_area text) TO authenticated;

GRANT EXECUTE ON FUNCTION public.is_customer_account() TO authenticated;

GRANT EXECUTE ON FUNCTION public.merchant_get_notifications() TO authenticated;

GRANT EXECUTE ON FUNCTION public.merchant_get_orders() TO authenticated;

GRANT EXECUTE ON FUNCTION public.merchant_get_store_orders(p_store_id uuid) TO authenticated;

GRANT EXECUTE ON FUNCTION public.merchant_get_store_service_areas(p_store_id uuid) TO authenticated;

GRANT EXECUTE ON FUNCTION public.merchant_is_approved(p_merchant_id uuid) TO anon;

GRANT EXECUTE ON FUNCTION public.merchant_is_approved(p_merchant_id uuid) TO authenticated;

GRANT EXECUTE ON FUNCTION public.merchant_mark_notification_read(p_notification_id uuid) TO authenticated;

GRANT EXECUTE ON FUNCTION public.merchant_owns_store(p_store_id uuid) TO authenticated;

GRANT EXECUTE ON FUNCTION public.merchant_request_service_area(p_store_id uuid, p_delivery_area_fee_id uuid) TO authenticated;

GRANT EXECUTE ON FUNCTION public.merchant_suspend_service_area(p_store_id uuid, p_delivery_area_fee_id uuid, p_reason text) TO authenticated;

GRANT EXECUTE ON FUNCTION public.merchant_update_order_status(p_order_id uuid, p_new_status text, p_note text) TO authenticated;

GRANT EXECUTE ON FUNCTION public.merchant_update_store_location(p_store_id uuid, p_latitude numeric, p_longitude numeric) TO authenticated;

GRANT EXECUTE ON FUNCTION public.place_customer_order(p_customer_name text, p_customer_phone text, p_customer_email text, p_address_line text, p_delivery_area text, p_delivery_instructions text, p_latitude numeric, p_longitude numeric, p_items jsonb, p_customer_note text) TO anon;

GRANT EXECUTE ON FUNCTION public.place_customer_order(p_customer_name text, p_customer_phone text, p_customer_email text, p_address_line text, p_delivery_area text, p_delivery_instructions text, p_latitude numeric, p_longitude numeric, p_items jsonb, p_customer_note text) TO authenticated;

GRANT EXECUTE ON FUNCTION public.place_customer_order_eft(p_customer_name text, p_customer_phone text, p_customer_email text, p_address_line text, p_delivery_area text, p_delivery_instructions text, p_latitude numeric, p_longitude numeric, p_items jsonb, p_customer_note text) TO anon;

GRANT EXECUTE ON FUNCTION public.place_customer_order_eft(p_customer_name text, p_customer_phone text, p_customer_email text, p_address_line text, p_delivery_area text, p_delivery_instructions text, p_latitude numeric, p_longitude numeric, p_items jsonb, p_customer_note text) TO authenticated;

GRANT EXECUTE ON FUNCTION public.resolve_delivery_area_fee_id(p_area text) TO anon;

GRANT EXECUTE ON FUNCTION public.resolve_delivery_area_fee_id(p_area text) TO authenticated;

GRANT EXECUTE ON FUNCTION public.review_merchant_application(p_application_id uuid, p_decision text, p_review_notes text) TO authenticated;

GRANT EXECUTE ON FUNCTION public.save_my_customer_profile(p_full_name text, p_phone text, p_address_line text, p_gate_number text, p_delivery_area text, p_latitude numeric, p_longitude numeric) TO authenticated;

GRANT EXECUTE ON FUNCTION public.store_can_deliver_to_area(p_store_id uuid, p_area text) TO anon;

GRANT EXECUTE ON FUNCTION public.store_can_deliver_to_area(p_store_id uuid, p_area text) TO authenticated;

GRANT USAGE ON SCHEMA private TO authenticated;

GRANT USAGE ON SCHEMA public TO PUBLIC;

GRANT USAGE ON SCHEMA public TO postgres;

GRANT USAGE ON SCHEMA public TO anon;

GRANT USAGE ON SCHEMA public TO authenticated;

GRANT USAGE ON SCHEMA public TO service_role;

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT SELECT, UPDATE, USAGE ON SEQUENCES TO postgres;

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO postgres;

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLES TO postgres;

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLES TO anon;

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLES TO authenticated;

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLES TO service_role;

SET LOCAL check_function_bodies = on;

COMMIT;

