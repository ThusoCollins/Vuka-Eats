// Generated from the connected Vuka Eats Supabase project on 2027-01-01.
// Includes public API types and private-schema function signatures. Regenerate after reviewed database changes; do not hand-edit.

export type Json =
  | string
  | number
  | boolean
  | null
  | { [key: string]: Json | undefined }
  | Json[]

export type Database = {
  // Allows to automatically instantiate createClient with right options
  // instead of createClient<Database, { PostgrestVersion: 'XX' }>(URL, KEY)
  __InternalSupabase: {
    PostgrestVersion: "17.2"
  }
  private: {
    Tables: {
      [_ in never]: never
    }
    Views: {
      [_ in never]: never
    }
    Functions: {
      assigned_driver: { Args: { p_id: string }; Returns: boolean }
      create_order_refund_request: {
        Args: { p_order_id: string; p_reason: string }
        Returns: undefined
      }
      driver_owns_order: { Args: { p_id: string }; Returns: boolean }
      is_admin: { Args: Record<PropertyKey, never>; Returns: boolean }
      is_customer_account: { Args: { p_user_id: string }; Returns: boolean }
      manages_order: { Args: { p_id: string }; Returns: boolean }
      owns_driver: { Args: { p_id: string }; Returns: boolean }
      owns_merchant: { Args: { p_id: string }; Returns: boolean }
      owns_order: { Args: { p_id: string }; Returns: boolean }
      owns_product: { Args: { p_id: string }; Returns: boolean }
      owns_store: { Args: { p_id: string }; Returns: boolean }
    }
    Enums: {
      [_ in never]: never
    }
    CompositeTypes: {
      [_ in never]: never
    }
  }
  public: {
    Tables: {
      commissions: {
        Row: {
          amount_cents: number
          created_at: string
          id: string
          merchant_id: string
          order_id: string
          rate_basis_points: number
        }
        ComputedFields: never
        Insert: {
          amount_cents: number
          created_at?: string
          id?: string
          merchant_id: string
          order_id: string
          rate_basis_points: number
        }
        Update: {
          amount_cents?: number
          created_at?: string
          id?: string
          merchant_id?: string
          order_id?: string
          rate_basis_points?: number
        }
        Relationships: [
          {
            foreignKeyName: "commissions_merchant_id_fkey"
            columns: ["merchant_id"]
            isOneToOne: false
            referencedRelation: "merchants"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "commissions_order_id_fkey"
            columns: ["order_id"]
            isOneToOne: false
            referencedRelation: "orders"
            referencedColumns: ["id"]
          },
        ]
      }
      customer_addresses: {
        Row: {
          address_line: string
          city: string | null
          created_at: string
          delivery_instructions: string | null
          id: string
          label: string | null
          latitude: number | null
          longitude: number | null
          phone: string
          postal_code: string | null
          province: string | null
          recipient_name: string
          suburb: string | null
          user_id: string | null
        }
        ComputedFields: never
        Insert: {
          address_line: string
          city?: string | null
          created_at?: string
          delivery_instructions?: string | null
          id?: string
          label?: string | null
          latitude?: number | null
          longitude?: number | null
          phone: string
          postal_code?: string | null
          province?: string | null
          recipient_name: string
          suburb?: string | null
          user_id?: string | null
        }
        Update: {
          address_line?: string
          city?: string | null
          created_at?: string
          delivery_instructions?: string | null
          id?: string
          label?: string | null
          latitude?: number | null
          longitude?: number | null
          phone?: string
          postal_code?: string | null
          province?: string | null
          recipient_name?: string
          suburb?: string | null
          user_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "customer_addresses_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "users"
            referencedColumns: ["id"]
          },
        ]
      }
      customer_profiles: {
        Row: {
          address_line: string | null
          delivery_area: string | null
          full_name: string
          gate_number: string | null
          latitude: number | null
          longitude: number | null
          phone: string
          updated_at: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          address_line?: string | null
          delivery_area?: string | null
          full_name: string
          gate_number?: string | null
          latitude?: number | null
          longitude?: number | null
          phone: string
          updated_at?: string
          user_id: string
        }
        Update: {
          address_line?: string | null
          delivery_area?: string | null
          full_name?: string
          gate_number?: string | null
          latitude?: number | null
          longitude?: number | null
          phone?: string
          updated_at?: string
          user_id?: string
        }
        Relationships: []
      }
      deliveries: {
        Row: {
          assigned_at: string | null
          created_at: string
          delivered_at: string | null
          delivery_notes: string | null
          driver_id: string | null
          id: string
          order_id: string
          picked_up_at: string | null
          proof_of_delivery_url: string | null
        }
        ComputedFields: never
        Insert: {
          assigned_at?: string | null
          created_at?: string
          delivered_at?: string | null
          delivery_notes?: string | null
          driver_id?: string | null
          id?: string
          order_id: string
          picked_up_at?: string | null
          proof_of_delivery_url?: string | null
        }
        Update: {
          assigned_at?: string | null
          created_at?: string
          delivered_at?: string | null
          delivery_notes?: string | null
          driver_id?: string | null
          id?: string
          order_id?: string
          picked_up_at?: string | null
          proof_of_delivery_url?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "deliveries_driver_id_fkey"
            columns: ["driver_id"]
            isOneToOne: false
            referencedRelation: "drivers"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "deliveries_order_id_fkey"
            columns: ["order_id"]
            isOneToOne: true
            referencedRelation: "orders"
            referencedColumns: ["id"]
          },
        ]
      }
      delivery_area_admin_notification_reads: {
        Row: {
          admin_user_id: string
          notification_id: string
          read_at: string
        }
        ComputedFields: never
        Insert: {
          admin_user_id: string
          notification_id: string
          read_at?: string
        }
        Update: {
          admin_user_id?: string
          notification_id?: string
          read_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "delivery_area_admin_notification_reads_notification_id_fkey"
            columns: ["notification_id"]
            isOneToOne: false
            referencedRelation: "delivery_area_admin_notifications"
            referencedColumns: ["id"]
          },
        ]
      }
      delivery_area_admin_notifications: {
        Row: {
          created_at: string
          id: string
          message: string
          metadata: NonNullable<Json>
          notification_type: string
          store_id: string
          title: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          id?: string
          message: string
          metadata?: NonNullable<Json>
          notification_type: string
          store_id: string
          title: string
        }
        Update: {
          created_at?: string
          id?: string
          message?: string
          metadata?: NonNullable<Json>
          notification_type?: string
          store_id?: string
          title?: string
        }
        Relationships: [
          {
            foreignKeyName: "delivery_area_admin_notifications_store_id_fkey"
            columns: ["store_id"]
            isOneToOne: false
            referencedRelation: "stores"
            referencedColumns: ["id"]
          },
        ]
      }
      delivery_area_aliases: {
        Row: {
          alias_key: string | null
          alias_name: string
          created_at: string
          created_by: string | null
          delivery_area_fee_id: string
          id: string
        }
        ComputedFields: never
        Insert: {
          alias_key?: never
          alias_name: string
          created_at?: string
          created_by?: string | null
          delivery_area_fee_id: string
          id?: string
        }
        Update: {
          alias_key?: never
          alias_name?: string
          created_at?: string
          created_by?: string | null
          delivery_area_fee_id?: string
          id?: string
        }
        Relationships: [
          {
            foreignKeyName: "delivery_area_aliases_delivery_area_fee_id_fkey"
            columns: ["delivery_area_fee_id"]
            isOneToOne: false
            referencedRelation: "delivery_area_fees"
            referencedColumns: ["id"]
          },
        ]
      }
      delivery_area_fees: {
        Row: {
          area_key: string | null
          area_name: string
          centre_latitude: number | null
          centre_longitude: number | null
          fee_cents: number
          id: string
          is_active: boolean
          updated_at: string
          updated_by: string | null
        }
        ComputedFields: never
        Insert: {
          area_key?: never
          area_name: string
          centre_latitude?: number | null
          centre_longitude?: number | null
          fee_cents: number
          id?: string
          is_active?: boolean
          updated_at?: string
          updated_by?: string | null
        }
        Update: {
          area_key?: never
          area_name?: string
          centre_latitude?: number | null
          centre_longitude?: number | null
          fee_cents?: number
          id?: string
          is_active?: boolean
          updated_at?: string
          updated_by?: string | null
        }
        Relationships: []
      }
      driver_applications: {
        Row: {
          application_status: string
          availability_notes: string | null
          created_at: string
          has_valid_drivers_licence: boolean
          id: string
          registration_plate: string
          residential_area: string
          review_notes: string | null
          reviewed_at: string | null
          reviewed_by: string | null
          service_area_id: string | null
          submitted_at: string
          updated_at: string
          user_id: string
          vehicle_type: string
        }
        ComputedFields: never
        Insert: {
          application_status?: string
          availability_notes?: string | null
          created_at?: string
          has_valid_drivers_licence?: boolean
          id?: string
          registration_plate: string
          residential_area: string
          review_notes?: string | null
          reviewed_at?: string | null
          reviewed_by?: string | null
          service_area_id?: string | null
          submitted_at?: string
          updated_at?: string
          user_id: string
          vehicle_type: string
        }
        Update: {
          application_status?: string
          availability_notes?: string | null
          created_at?: string
          has_valid_drivers_licence?: boolean
          id?: string
          registration_plate?: string
          residential_area?: string
          review_notes?: string | null
          reviewed_at?: string | null
          reviewed_by?: string | null
          service_area_id?: string | null
          submitted_at?: string
          updated_at?: string
          user_id?: string
          vehicle_type?: string
        }
        Relationships: [
          {
            foreignKeyName: "driver_applications_reviewed_by_fkey"
            columns: ["reviewed_by"]
            isOneToOne: false
            referencedRelation: "users"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "driver_applications_service_area_id_fkey"
            columns: ["service_area_id"]
            isOneToOne: false
            referencedRelation: "service_areas"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "driver_applications_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: true
            referencedRelation: "users"
            referencedColumns: ["id"]
          },
        ]
      }
      driver_documents: {
        Row: {
          application_id: string
          document_type: string
          id: string
          review_note: string | null
          review_status: string
          reviewed_at: string | null
          reviewed_by: string | null
          storage_object_path: string
          uploaded_at: string
        }
        ComputedFields: never
        Insert: {
          application_id: string
          document_type: string
          id?: string
          review_note?: string | null
          review_status?: string
          reviewed_at?: string | null
          reviewed_by?: string | null
          storage_object_path: string
          uploaded_at?: string
        }
        Update: {
          application_id?: string
          document_type?: string
          id?: string
          review_note?: string | null
          review_status?: string
          reviewed_at?: string | null
          reviewed_by?: string | null
          storage_object_path?: string
          uploaded_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "driver_documents_application_id_fkey"
            columns: ["application_id"]
            isOneToOne: false
            referencedRelation: "driver_applications"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "driver_documents_reviewed_by_fkey"
            columns: ["reviewed_by"]
            isOneToOne: false
            referencedRelation: "users"
            referencedColumns: ["id"]
          },
        ]
      }
      driver_earnings: {
        Row: {
          amount_cents: number
          created_at: string
          driver_id: string
          id: string
          order_id: string
          paid_at: string | null
          payout_reference: string | null
          status: string
        }
        ComputedFields: never
        Insert: {
          amount_cents: number
          created_at?: string
          driver_id: string
          id?: string
          order_id: string
          paid_at?: string | null
          payout_reference?: string | null
          status?: string
        }
        Update: {
          amount_cents?: number
          created_at?: string
          driver_id?: string
          id?: string
          order_id?: string
          paid_at?: string | null
          payout_reference?: string | null
          status?: string
        }
        Relationships: [
          {
            foreignKeyName: "driver_earnings_driver_id_fkey"
            columns: ["driver_id"]
            isOneToOne: false
            referencedRelation: "drivers"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "driver_earnings_order_id_fkey"
            columns: ["order_id"]
            isOneToOne: true
            referencedRelation: "orders"
            referencedColumns: ["id"]
          },
        ]
      }
      drivers: {
        Row: {
          created_at: string
          id: string
          is_available: boolean
          registration_plate: string | null
          updated_at: string
          user_id: string
          vehicle_type: string | null
          verification_status: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          id?: string
          is_available?: boolean
          registration_plate?: string | null
          updated_at?: string
          user_id: string
          vehicle_type?: string | null
          verification_status?: string
        }
        Update: {
          created_at?: string
          id?: string
          is_available?: boolean
          registration_plate?: string | null
          updated_at?: string
          user_id?: string
          vehicle_type?: string | null
          verification_status?: string
        }
        Relationships: [
          {
            foreignKeyName: "drivers_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: true
            referencedRelation: "users"
            referencedColumns: ["id"]
          },
        ]
      }
      eft_bank_settings: {
        Row: {
          account_holder: string
          account_number: string
          account_type: string
          bank_name: string
          branch_code: string
          is_configured: boolean
          payment_instructions: string
          singleton: boolean
          updated_at: string
          updated_by: string | null
        }
        ComputedFields: never
        Insert: {
          account_holder?: string
          account_number?: string
          account_type?: string
          bank_name?: string
          branch_code?: string
          is_configured?: boolean
          payment_instructions?: string
          singleton?: boolean
          updated_at?: string
          updated_by?: string | null
        }
        Update: {
          account_holder?: string
          account_number?: string
          account_type?: string
          bank_name?: string
          branch_code?: string
          is_configured?: boolean
          payment_instructions?: string
          singleton?: boolean
          updated_at?: string
          updated_by?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "eft_bank_settings_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "users"
            referencedColumns: ["id"]
          },
        ]
      }
      merchant_applications: {
        Row: {
          application_status: string
          area: string
          business_description: string | null
          business_name: string
          city: string
          closing_time: string | null
          contact_email: string
          contact_person: string
          contact_phone: string
          food_category: string
          id: string
          merchant_id: string | null
          merchant_type: string
          opening_time: string | null
          operating_days: string[]
          registration_number: string | null
          registration_status: string
          review_notes: string | null
          reviewed_at: string | null
          reviewed_by: string | null
          store_id: string | null
          street_address: string
          submitted_at: string
          updated_at: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          application_status?: string
          area: string
          business_description?: string | null
          business_name: string
          city?: string
          closing_time?: string | null
          contact_email: string
          contact_person: string
          contact_phone: string
          food_category: string
          id?: string
          merchant_id?: string | null
          merchant_type: string
          opening_time?: string | null
          operating_days?: string[]
          registration_number?: string | null
          registration_status?: string
          review_notes?: string | null
          reviewed_at?: string | null
          reviewed_by?: string | null
          store_id?: string | null
          street_address: string
          submitted_at?: string
          updated_at?: string
          user_id: string
        }
        Update: {
          application_status?: string
          area?: string
          business_description?: string | null
          business_name?: string
          city?: string
          closing_time?: string | null
          contact_email?: string
          contact_person?: string
          contact_phone?: string
          food_category?: string
          id?: string
          merchant_id?: string | null
          merchant_type?: string
          opening_time?: string | null
          operating_days?: string[]
          registration_number?: string | null
          registration_status?: string
          review_notes?: string | null
          reviewed_at?: string | null
          reviewed_by?: string | null
          store_id?: string | null
          street_address?: string
          submitted_at?: string
          updated_at?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "merchant_applications_merchant_id_fkey"
            columns: ["merchant_id"]
            isOneToOne: false
            referencedRelation: "merchants"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "merchant_applications_reviewed_by_fkey"
            columns: ["reviewed_by"]
            isOneToOne: false
            referencedRelation: "users"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "merchant_applications_store_id_fkey"
            columns: ["store_id"]
            isOneToOne: false
            referencedRelation: "stores"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "merchant_applications_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "users"
            referencedColumns: ["id"]
          },
        ]
      }
      merchant_notifications: {
        Row: {
          created_at: string
          id: string
          message: string
          metadata: NonNullable<Json>
          notification_type: string
          read_at: string | null
          recipient_user_id: string
          store_id: string
          title: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          id?: string
          message: string
          metadata?: NonNullable<Json>
          notification_type: string
          read_at?: string | null
          recipient_user_id: string
          store_id: string
          title: string
        }
        Update: {
          created_at?: string
          id?: string
          message?: string
          metadata?: NonNullable<Json>
          notification_type?: string
          read_at?: string | null
          recipient_user_id?: string
          store_id?: string
          title?: string
        }
        Relationships: [
          {
            foreignKeyName: "merchant_notifications_store_id_fkey"
            columns: ["store_id"]
            isOneToOne: false
            referencedRelation: "stores"
            referencedColumns: ["id"]
          },
        ]
      }
      merchant_payout_items: {
        Row: {
          amount_cents: number
          created_at: string
          id: string
          order_id: string
          payout_id: string
        }
        ComputedFields: never
        Insert: {
          amount_cents: number
          created_at?: string
          id?: string
          order_id: string
          payout_id: string
        }
        Update: {
          amount_cents?: number
          created_at?: string
          id?: string
          order_id?: string
          payout_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "merchant_payout_items_order_id_fkey"
            columns: ["order_id"]
            isOneToOne: true
            referencedRelation: "order_financial_ledger"
            referencedColumns: ["order_id"]
          },
          {
            foreignKeyName: "merchant_payout_items_payout_id_fkey"
            columns: ["payout_id"]
            isOneToOne: false
            referencedRelation: "merchant_payouts"
            referencedColumns: ["id"]
          },
        ]
      }
      merchant_payouts: {
        Row: {
          amount_cents: number
          created_at: string
          created_by: string | null
          id: string
          merchant_id: string
          order_count: number
          paid_at: string
          payout_reference: string
        }
        ComputedFields: never
        Insert: {
          amount_cents?: number
          created_at?: string
          created_by?: string | null
          id?: string
          merchant_id: string
          order_count?: number
          paid_at?: string
          payout_reference: string
        }
        Update: {
          amount_cents?: number
          created_at?: string
          created_by?: string | null
          id?: string
          merchant_id?: string
          order_count?: number
          paid_at?: string
          payout_reference?: string
        }
        Relationships: [
          {
            foreignKeyName: "merchant_payouts_merchant_id_fkey"
            columns: ["merchant_id"]
            isOneToOne: false
            referencedRelation: "merchants"
            referencedColumns: ["id"]
          },
        ]
      }
      merchants: {
        Row: {
          contact_email: string | null
          contact_person: string | null
          created_at: string
          id: string
          legal_name: string
          merchant_type: string
          owner_user_id: string
          registration_number: string | null
          trading_name: string
          verification_status: string
        }
        ComputedFields: never
        Insert: {
          contact_email?: string | null
          contact_person?: string | null
          created_at?: string
          id?: string
          legal_name: string
          merchant_type?: string
          owner_user_id: string
          registration_number?: string | null
          trading_name: string
          verification_status?: string
        }
        Update: {
          contact_email?: string | null
          contact_person?: string | null
          created_at?: string
          id?: string
          legal_name?: string
          merchant_type?: string
          owner_user_id?: string
          registration_number?: string | null
          trading_name?: string
          verification_status?: string
        }
        Relationships: [
          {
            foreignKeyName: "merchants_owner_user_id_fkey"
            columns: ["owner_user_id"]
            isOneToOne: false
            referencedRelation: "users"
            referencedColumns: ["id"]
          },
        ]
      }
      order_events: {
        Row: {
          actor_user_id: string | null
          created_at: string
          from_status: Database["public"]["Enums"]["order_status"] | null
          id: string
          note: string | null
          order_id: string
          to_status: Database["public"]["Enums"]["order_status"]
        }
        ComputedFields: never
        Insert: {
          actor_user_id?: string | null
          created_at?: string
          from_status?: Database["public"]["Enums"]["order_status"] | null
          id?: string
          note?: string | null
          order_id: string
          to_status: Database["public"]["Enums"]["order_status"]
        }
        Update: {
          actor_user_id?: string | null
          created_at?: string
          from_status?: Database["public"]["Enums"]["order_status"] | null
          id?: string
          note?: string | null
          order_id?: string
          to_status?: Database["public"]["Enums"]["order_status"]
        }
        Relationships: [
          {
            foreignKeyName: "order_events_actor_user_id_fkey"
            columns: ["actor_user_id"]
            isOneToOne: false
            referencedRelation: "users"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "order_events_order_id_fkey"
            columns: ["order_id"]
            isOneToOne: false
            referencedRelation: "orders"
            referencedColumns: ["id"]
          },
        ]
      }
      order_financial_ledger: {
        Row: {
          created_at: string
          delivery_fee_cents: number
          delivery_margin_cents: number
          driver_earning_cents: number
          driver_payout_state: string
          food_subtotal_cents: number
          fulfilment_state: string
          id: string
          merchant_id: string
          order_id: string
          payment_provider: string
          payment_state: string
          provider_payment_reference: string | null
          service_fee_cents: number
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          delivery_fee_cents: number
          delivery_margin_cents: number
          driver_earning_cents: number
          driver_payout_state?: string
          food_subtotal_cents: number
          fulfilment_state?: string
          id?: string
          merchant_id: string
          order_id: string
          payment_provider?: string
          payment_state?: string
          provider_payment_reference?: string | null
          service_fee_cents: number
          updated_at?: string
        }
        Update: {
          created_at?: string
          delivery_fee_cents?: number
          delivery_margin_cents?: number
          driver_earning_cents?: number
          driver_payout_state?: string
          food_subtotal_cents?: number
          fulfilment_state?: string
          id?: string
          merchant_id?: string
          order_id?: string
          payment_provider?: string
          payment_state?: string
          provider_payment_reference?: string | null
          service_fee_cents?: number
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "order_financial_ledger_merchant_id_fkey"
            columns: ["merchant_id"]
            isOneToOne: false
            referencedRelation: "merchants"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "order_financial_ledger_order_id_fkey"
            columns: ["order_id"]
            isOneToOne: true
            referencedRelation: "orders"
            referencedColumns: ["id"]
          },
        ]
      }
      order_items: {
        Row: {
          id: string
          line_total_cents: number
          order_id: string
          product_id: string | null
          product_name_snapshot: string
          quantity: number
          selected_options: NonNullable<Json>
          unit_price_cents: number
        }
        ComputedFields: never
        Insert: {
          id?: string
          line_total_cents: number
          order_id: string
          product_id?: string | null
          product_name_snapshot: string
          quantity: number
          selected_options?: NonNullable<Json>
          unit_price_cents: number
        }
        Update: {
          id?: string
          line_total_cents?: number
          order_id?: string
          product_id?: string | null
          product_name_snapshot?: string
          quantity?: number
          selected_options?: NonNullable<Json>
          unit_price_cents?: number
        }
        Relationships: [
          {
            foreignKeyName: "order_items_order_id_fkey"
            columns: ["order_id"]
            isOneToOne: false
            referencedRelation: "orders"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "order_items_product_id_fkey"
            columns: ["product_id"]
            isOneToOne: false
            referencedRelation: "products"
            referencedColumns: ["id"]
          },
        ]
      }
      order_refunds: {
        Row: {
          amount_cents: number
          approved_at: string | null
          approved_by: string | null
          bank_transfer_reference: string | null
          id: string
          order_id: string
          payment_id: string
          reason: string
          recorded_by: string | null
          refunded_at: string | null
          requested_at: string
          status: string
        }
        ComputedFields: never
        Insert: {
          amount_cents: number
          approved_at?: string | null
          approved_by?: string | null
          bank_transfer_reference?: string | null
          id?: string
          order_id: string
          payment_id: string
          reason: string
          recorded_by?: string | null
          refunded_at?: string | null
          requested_at?: string
          status?: string
        }
        Update: {
          amount_cents?: number
          approved_at?: string | null
          approved_by?: string | null
          bank_transfer_reference?: string | null
          id?: string
          order_id?: string
          payment_id?: string
          reason?: string
          recorded_by?: string | null
          refunded_at?: string | null
          requested_at?: string
          status?: string
        }
        Relationships: [
          {
            foreignKeyName: "order_refunds_approved_by_fkey"
            columns: ["approved_by"]
            isOneToOne: false
            referencedRelation: "users"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "order_refunds_order_id_fkey"
            columns: ["order_id"]
            isOneToOne: true
            referencedRelation: "orders"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "order_refunds_payment_id_fkey"
            columns: ["payment_id"]
            isOneToOne: true
            referencedRelation: "payments"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "order_refunds_recorded_by_fkey"
            columns: ["recorded_by"]
            isOneToOne: false
            referencedRelation: "users"
            referencedColumns: ["id"]
          },
        ]
      }
      orders: {
        Row: {
          address_id: string
          created_at: string
          currency: string
          customer_id: string | null
          customer_note: string | null
          delivery_area: string | null
          delivery_fee_cents: number
          delivery_instructions: string | null
          delivery_pin: string | null
          delivery_pin_attempts: number
          delivery_pin_hash: string | null
          delivery_pin_verified_at: string | null
          discount_cents: number
          driver_earning_cents_snapshot: number | null
          guest_access_token: string
          guest_email: string | null
          guest_name: string | null
          guest_phone: string | null
          id: string
          order_number: number
          payment_method: string
          service_fee_cents: number
          service_fee_rate_basis_points: number | null
          status: Database["public"]["Enums"]["order_status"]
          store_id: string
          subtotal_cents: number
          total_cents: number
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          address_id: string
          created_at?: string
          currency?: string
          customer_id?: string | null
          customer_note?: string | null
          delivery_area?: string | null
          delivery_fee_cents: number
          delivery_instructions?: string | null
          delivery_pin?: string | null
          delivery_pin_attempts?: number
          delivery_pin_hash?: string | null
          delivery_pin_verified_at?: string | null
          discount_cents?: number
          driver_earning_cents_snapshot?: number | null
          guest_access_token?: string
          guest_email?: string | null
          guest_name?: string | null
          guest_phone?: string | null
          id?: string
          order_number?: number
          payment_method?: string
          service_fee_cents?: number
          service_fee_rate_basis_points?: number | null
          status?: Database["public"]["Enums"]["order_status"]
          store_id: string
          subtotal_cents: number
          total_cents: number
          updated_at?: string
        }
        Update: {
          address_id?: string
          created_at?: string
          currency?: string
          customer_id?: string | null
          customer_note?: string | null
          delivery_area?: string | null
          delivery_fee_cents?: number
          delivery_instructions?: string | null
          delivery_pin?: string | null
          delivery_pin_attempts?: number
          delivery_pin_hash?: string | null
          delivery_pin_verified_at?: string | null
          discount_cents?: number
          driver_earning_cents_snapshot?: number | null
          guest_access_token?: string
          guest_email?: string | null
          guest_name?: string | null
          guest_phone?: string | null
          id?: string
          order_number?: number
          payment_method?: string
          service_fee_cents?: number
          service_fee_rate_basis_points?: number | null
          status?: Database["public"]["Enums"]["order_status"]
          store_id?: string
          subtotal_cents?: number
          total_cents?: number
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "orders_address_id_fkey"
            columns: ["address_id"]
            isOneToOne: false
            referencedRelation: "customer_addresses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "orders_customer_id_fkey"
            columns: ["customer_id"]
            isOneToOne: false
            referencedRelation: "users"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "orders_store_id_fkey"
            columns: ["store_id"]
            isOneToOne: false
            referencedRelation: "stores"
            referencedColumns: ["id"]
          },
        ]
      }
      payments: {
        Row: {
          amount_cents: number
          bank_statement_reference: string | null
          created_at: string
          currency: string
          id: string
          order_id: string
          provider: string
          provider_reference: string | null
          status: Database["public"]["Enums"]["payment_status"]
          verified_at: string | null
          verified_by: string | null
        }
        ComputedFields: never
        Insert: {
          amount_cents: number
          bank_statement_reference?: string | null
          created_at?: string
          currency?: string
          id?: string
          order_id: string
          provider: string
          provider_reference?: string | null
          status?: Database["public"]["Enums"]["payment_status"]
          verified_at?: string | null
          verified_by?: string | null
        }
        Update: {
          amount_cents?: number
          bank_statement_reference?: string | null
          created_at?: string
          currency?: string
          id?: string
          order_id?: string
          provider?: string
          provider_reference?: string | null
          status?: Database["public"]["Enums"]["payment_status"]
          verified_at?: string | null
          verified_by?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "payments_order_id_fkey"
            columns: ["order_id"]
            isOneToOne: false
            referencedRelation: "orders"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_verified_by_fkey"
            columns: ["verified_by"]
            isOneToOne: false
            referencedRelation: "users"
            referencedColumns: ["id"]
          },
        ]
      }
      payouts: {
        Row: {
          amount_cents: number
          created_at: string
          driver_id: string | null
          id: string
          merchant_id: string | null
          provider_reference: string | null
          status: string
        }
        ComputedFields: never
        Insert: {
          amount_cents: number
          created_at?: string
          driver_id?: string | null
          id?: string
          merchant_id?: string | null
          provider_reference?: string | null
          status?: string
        }
        Update: {
          amount_cents?: number
          created_at?: string
          driver_id?: string | null
          id?: string
          merchant_id?: string | null
          provider_reference?: string | null
          status?: string
        }
        Relationships: [
          {
            foreignKeyName: "payouts_driver_id_fkey"
            columns: ["driver_id"]
            isOneToOne: false
            referencedRelation: "drivers"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payouts_merchant_id_fkey"
            columns: ["merchant_id"]
            isOneToOne: false
            referencedRelation: "merchants"
            referencedColumns: ["id"]
          },
        ]
      }
      platform_financial_settings: {
        Row: {
          driver_earning_cents: number
          service_fee_basis_points: number
          singleton: boolean
          updated_at: string
          updated_by: string | null
        }
        ComputedFields: never
        Insert: {
          driver_earning_cents?: number
          service_fee_basis_points?: number
          singleton?: boolean
          updated_at?: string
          updated_by?: string | null
        }
        Update: {
          driver_earning_cents?: number
          service_fee_basis_points?: number
          singleton?: boolean
          updated_at?: string
          updated_by?: string | null
        }
        Relationships: []
      }
      product_categories: {
        Row: {
          id: string
          name: string
          parent_id: string | null
          regulated: boolean
          slug: string
        }
        ComputedFields: never
        Insert: {
          id?: string
          name: string
          parent_id?: string | null
          regulated?: boolean
          slug: string
        }
        Update: {
          id?: string
          name?: string
          parent_id?: string | null
          regulated?: boolean
          slug?: string
        }
        Relationships: [
          {
            foreignKeyName: "product_categories_parent_id_fkey"
            columns: ["parent_id"]
            isOneToOne: false
            referencedRelation: "product_categories"
            referencedColumns: ["id"]
          },
        ]
      }
      product_options: {
        Row: {
          id: string
          name: string
          options: NonNullable<Json>
          product_id: string
          required: boolean
        }
        ComputedFields: never
        Insert: {
          id?: string
          name: string
          options?: NonNullable<Json>
          product_id: string
          required?: boolean
        }
        Update: {
          id?: string
          name?: string
          options?: NonNullable<Json>
          product_id?: string
          required?: boolean
        }
        Relationships: [
          {
            foreignKeyName: "product_options_product_id_fkey"
            columns: ["product_id"]
            isOneToOne: false
            referencedRelation: "products"
            referencedColumns: ["id"]
          },
        ]
      }
      products: {
        Row: {
          category_id: string | null
          created_at: string
          description: string | null
          id: string
          image_url: string | null
          is_available: boolean
          name: string
          price_cents: number
          sku: string | null
          stock_quantity: number | null
          store_id: string
        }
        ComputedFields: never
        Insert: {
          category_id?: string | null
          created_at?: string
          description?: string | null
          id?: string
          image_url?: string | null
          is_available?: boolean
          name: string
          price_cents: number
          sku?: string | null
          stock_quantity?: number | null
          store_id: string
        }
        Update: {
          category_id?: string | null
          created_at?: string
          description?: string | null
          id?: string
          image_url?: string | null
          is_available?: boolean
          name?: string
          price_cents?: number
          sku?: string | null
          stock_quantity?: number | null
          store_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "products_category_id_fkey"
            columns: ["category_id"]
            isOneToOne: false
            referencedRelation: "product_categories"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "products_store_id_fkey"
            columns: ["store_id"]
            isOneToOne: false
            referencedRelation: "stores"
            referencedColumns: ["id"]
          },
        ]
      }
      service_areas: {
        Row: {
          boundary_geojson: Json | null
          created_at: string
          id: string
          is_active: boolean
          name: string
        }
        ComputedFields: never
        Insert: {
          boundary_geojson?: Json | null
          created_at?: string
          id?: string
          is_active?: boolean
          name: string
        }
        Update: {
          boundary_geojson?: Json | null
          created_at?: string
          id?: string
          is_active?: boolean
          name?: string
        }
        Relationships: []
      }
      staff_account_status_events: {
        Row: {
          changed_by: string
          created_at: string
          id: string
          new_is_active: boolean
          old_is_active: boolean
          reason: string
          staff_user_id: string
        }
        ComputedFields: never
        Insert: {
          changed_by: string
          created_at?: string
          id?: string
          new_is_active: boolean
          old_is_active: boolean
          reason: string
          staff_user_id: string
        }
        Update: {
          changed_by?: string
          created_at?: string
          id?: string
          new_is_active?: boolean
          old_is_active?: boolean
          reason?: string
          staff_user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "staff_account_status_events_changed_by_fkey"
            columns: ["changed_by"]
            isOneToOne: false
            referencedRelation: "users"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "staff_account_status_events_staff_user_id_fkey"
            columns: ["staff_user_id"]
            isOneToOne: false
            referencedRelation: "users"
            referencedColumns: ["id"]
          },
        ]
      }
      store_delivery_area_configuration_events: {
        Row: {
          actor_role: string
          actor_user_id: string | null
          created_at: string
          delivery_area_fee_id: string | null
          details: NonNullable<Json>
          event_type: string
          id: string
          reason: string | null
          store_id: string | null
        }
        ComputedFields: never
        Insert: {
          actor_role: string
          actor_user_id?: string | null
          created_at?: string
          delivery_area_fee_id?: string | null
          details?: NonNullable<Json>
          event_type: string
          id?: string
          reason?: string | null
          store_id?: string | null
        }
        Update: {
          actor_role?: string
          actor_user_id?: string | null
          created_at?: string
          delivery_area_fee_id?: string | null
          details?: NonNullable<Json>
          event_type?: string
          id?: string
          reason?: string | null
          store_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "store_delivery_area_configuration_eve_delivery_area_fee_id_fkey"
            columns: ["delivery_area_fee_id"]
            isOneToOne: false
            referencedRelation: "delivery_area_fees"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "store_delivery_area_configuration_events_store_id_fkey"
            columns: ["store_id"]
            isOneToOne: false
            referencedRelation: "stores"
            referencedColumns: ["id"]
          },
        ]
      }
      store_delivery_area_exclusions: {
        Row: {
          created_at: string
          created_by: string
          delivery_area_fee_id: string
          id: string
          reason: string
          store_id: string
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          created_by: string
          delivery_area_fee_id: string
          id?: string
          reason: string
          store_id: string
          updated_at?: string
        }
        Update: {
          created_at?: string
          created_by?: string
          delivery_area_fee_id?: string
          id?: string
          reason?: string
          store_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "store_delivery_area_exclusions_delivery_area_fee_id_fkey"
            columns: ["delivery_area_fee_id"]
            isOneToOne: false
            referencedRelation: "delivery_area_fees"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "store_delivery_area_exclusions_store_id_fkey"
            columns: ["store_id"]
            isOneToOne: false
            referencedRelation: "stores"
            referencedColumns: ["id"]
          },
        ]
      }
      store_hours: {
        Row: {
          closes_at: string | null
          id: string
          is_closed: boolean
          opens_at: string | null
          store_id: string
          weekday: number
        }
        ComputedFields: never
        Insert: {
          closes_at?: string | null
          id?: string
          is_closed?: boolean
          opens_at?: string | null
          store_id: string
          weekday: number
        }
        Update: {
          closes_at?: string | null
          id?: string
          is_closed?: boolean
          opens_at?: string | null
          store_id?: string
          weekday?: number
        }
        Relationships: [
          {
            foreignKeyName: "store_hours_store_id_fkey"
            columns: ["store_id"]
            isOneToOne: false
            referencedRelation: "stores"
            referencedColumns: ["id"]
          },
        ]
      }
      store_service_area_events: {
        Row: {
          actor_role: string
          actor_user_id: string | null
          created_at: string
          delivery_area_fee_id: string
          event_type: string
          id: string
          new_status: string
          previous_status: string | null
          reason: string | null
          store_id: string
          store_service_area_id: string
        }
        ComputedFields: never
        Insert: {
          actor_role: string
          actor_user_id?: string | null
          created_at?: string
          delivery_area_fee_id: string
          event_type: string
          id?: string
          new_status: string
          previous_status?: string | null
          reason?: string | null
          store_id: string
          store_service_area_id: string
        }
        Update: {
          actor_role?: string
          actor_user_id?: string | null
          created_at?: string
          delivery_area_fee_id?: string
          event_type?: string
          id?: string
          new_status?: string
          previous_status?: string | null
          reason?: string | null
          store_id?: string
          store_service_area_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "store_service_area_events_delivery_area_fee_id_fkey"
            columns: ["delivery_area_fee_id"]
            isOneToOne: false
            referencedRelation: "delivery_area_fees"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "store_service_area_events_store_id_fkey"
            columns: ["store_id"]
            isOneToOne: false
            referencedRelation: "stores"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "store_service_area_events_store_service_area_id_fkey"
            columns: ["store_service_area_id"]
            isOneToOne: false
            referencedRelation: "store_service_areas"
            referencedColumns: ["id"]
          },
        ]
      }
      store_service_areas: {
        Row: {
          created_at: string
          delivery_area_fee_id: string
          id: string
          is_primary: boolean
          requested_at: string
          requested_by: string | null
          review_note: string | null
          reviewed_at: string | null
          reviewed_by: string | null
          status: string
          store_id: string
          suspended_at: string | null
          suspended_by: string | null
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          delivery_area_fee_id: string
          id?: string
          is_primary?: boolean
          requested_at?: string
          requested_by?: string | null
          review_note?: string | null
          reviewed_at?: string | null
          reviewed_by?: string | null
          status?: string
          store_id: string
          suspended_at?: string | null
          suspended_by?: string | null
          updated_at?: string
        }
        Update: {
          created_at?: string
          delivery_area_fee_id?: string
          id?: string
          is_primary?: boolean
          requested_at?: string
          requested_by?: string | null
          review_note?: string | null
          reviewed_at?: string | null
          reviewed_by?: string | null
          status?: string
          store_id?: string
          suspended_at?: string | null
          suspended_by?: string | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "store_service_areas_delivery_area_fee_id_fkey"
            columns: ["delivery_area_fee_id"]
            isOneToOne: false
            referencedRelation: "delivery_area_fees"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "store_service_areas_store_id_fkey"
            columns: ["store_id"]
            isOneToOne: false
            referencedRelation: "stores"
            referencedColumns: ["id"]
          },
        ]
      }
      stores: {
        Row: {
          address: string
          category: string
          created_at: string
          delivery_area: string | null
          delivery_area_key: string | null
          delivery_fee_cents: number
          delivery_radius_km: number
          description: string | null
          id: string
          is_open: boolean
          is_published: boolean
          latitude: number | null
          longitude: number | null
          merchant_id: string
          name: string
          phone: string | null
          publication_review_notes: string | null
          publication_review_status: string
          publication_reviewed_at: string | null
          publication_reviewed_by: string | null
          service_area_id: string | null
          slug: string
        }
        ComputedFields: never
        Insert: {
          address: string
          category: string
          created_at?: string
          delivery_area?: string | null
          delivery_area_key?: string | null
          delivery_fee_cents?: number
          delivery_radius_km?: number
          description?: string | null
          id?: string
          is_open?: boolean
          is_published?: boolean
          latitude?: number | null
          longitude?: number | null
          merchant_id: string
          name: string
          phone?: string | null
          publication_review_notes?: string | null
          publication_review_status?: string
          publication_reviewed_at?: string | null
          publication_reviewed_by?: string | null
          service_area_id?: string | null
          slug: string
        }
        Update: {
          address?: string
          category?: string
          created_at?: string
          delivery_area?: string | null
          delivery_area_key?: string | null
          delivery_fee_cents?: number
          delivery_radius_km?: number
          description?: string | null
          id?: string
          is_open?: boolean
          is_published?: boolean
          latitude?: number | null
          longitude?: number | null
          merchant_id?: string
          name?: string
          phone?: string | null
          publication_review_notes?: string | null
          publication_review_status?: string
          publication_reviewed_at?: string | null
          publication_reviewed_by?: string | null
          service_area_id?: string | null
          slug?: string
        }
        Relationships: [
          {
            foreignKeyName: "stores_merchant_id_fkey"
            columns: ["merchant_id"]
            isOneToOne: false
            referencedRelation: "merchants"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "stores_publication_reviewed_by_fkey"
            columns: ["publication_reviewed_by"]
            isOneToOne: false
            referencedRelation: "users"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "stores_service_area_id_fkey"
            columns: ["service_area_id"]
            isOneToOne: false
            referencedRelation: "service_areas"
            referencedColumns: ["id"]
          },
        ]
      }
      users: {
        Row: {
          created_at: string
          email: string | null
          full_name: string
          id: string
          is_active: boolean
          phone: string | null
          role: Database["public"]["Enums"]["account_role"]
          suspended_at: string | null
          suspension_reason: string | null
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          email?: string | null
          full_name: string
          id: string
          is_active?: boolean
          phone?: string | null
          role?: Database["public"]["Enums"]["account_role"]
          suspended_at?: string | null
          suspension_reason?: string | null
        }
        Update: {
          created_at?: string
          email?: string | null
          full_name?: string
          id?: string
          is_active?: boolean
          phone?: string | null
          role?: Database["public"]["Enums"]["account_role"]
          suspended_at?: string | null
          suspension_reason?: string | null
        }
        Relationships: []
      }
    }
    Views: {
      [_ in never]: never
    }
    Functions: {
      account_type_available: {
        Args: { p_requested_type: string }
        Returns: boolean
      }
      admin_approve_order_refund: {
        Args: { p_refund_id: string }
        Returns: boolean
      }
      admin_get_delivery_area_notifications: {
        Args: Record<PropertyKey, never>
        Returns: Json
      }
      admin_get_eft_bank_settings: {
        Args: Record<PropertyKey, never>
        Returns: Json
      }
      admin_get_financial_settings: {
        Args: Record<PropertyKey, never>
        Returns: Json
      }
      admin_list_delivery_area_fees: {
        Args: Record<PropertyKey, never>
        Returns: Json
      }
      admin_list_driver_earnings: { Args: { p_status?: string }; Returns: Json }
      admin_list_merchant_settlements: {
        Args: Record<PropertyKey, never>
        Returns: Json
      }
      admin_list_order_financial_ledger: {
        Args: { p_fulfilment_state?: string }
        Returns: Json
      }
      admin_list_pending_eft_payments: {
        Args: Record<PropertyKey, never>
        Returns: Json
      }
      admin_list_pending_order_refunds: {
        Args: Record<PropertyKey, never>
        Returns: Json
      }
      admin_list_staff_accounts: {
        Args: Record<PropertyKey, never>
        Returns: Json
      }
      admin_list_store_delivery_area_configuration_events: {
        Args: { p_store_id?: string }
        Returns: Json
      }
      admin_list_store_delivery_radius_settings: {
        Args: Record<PropertyKey, never>
        Returns: Json
      }
      admin_list_store_service_area_events: {
        Args: { p_store_id: string }
        Returns: Json
      }
      admin_list_store_service_area_requests: {
        Args: Record<PropertyKey, never>
        Returns: Json
      }
      admin_list_stores_for_review: {
        Args: Record<PropertyKey, never>
        Returns: {
          delivery_area: string
          is_open: boolean
          is_published: boolean
          merchant_contact_email: string
          merchant_contact_person: string
          merchant_id: string
          merchant_name: string
          products: Json
          publication_review_notes: string
          publication_review_status: string
          publication_reviewed_at: string
          store_address: string
          store_category: string
          store_description: string
          store_hours: Json
          store_id: string
          store_name: string
          store_phone: string
          store_slug: string
        }[]
      }
      admin_mark_delivery_area_notification_read: {
        Args: { p_notification_id: string }
        Returns: boolean
      }
      admin_mark_driver_earning_paid: {
        Args: { p_earning_id: string; p_payout_reference: string }
        Returns: boolean
      }
      admin_mark_driver_payout_paid: {
        Args: { p_driver_id: string; p_payout_reference: string }
        Returns: Json
      }
      admin_mark_eft_payment_received: {
        Args: { p_bank_statement_reference: string; p_payment_id: string }
        Returns: boolean
      }
      admin_mark_merchant_payout_paid: {
        Args: { p_merchant_id: string; p_payout_reference: string }
        Returns: Json
      }
      admin_mark_order_refund_paid: {
        Args: { p_bank_transfer_reference: string; p_refund_id: string }
        Returns: boolean
      }
      admin_review_driver_application: {
        Args: {
          p_application_id: string
          p_decision: string
          p_review_notes?: string
        }
        Returns: boolean
      }
      admin_review_store: {
        Args: {
          p_decision: string
          p_review_notes?: string
          p_store_id: string
        }
        Returns: string
      }
      admin_review_store_service_area: {
        Args: {
          p_decision: string
          p_delivery_area_fee_id: string
          p_reason?: string
          p_store_id: string
        }
        Returns: boolean
      }
      admin_save_delivery_area_alias: {
        Args: { p_alias_name: string; p_delivery_area_fee_id: string }
        Returns: string
      }
      admin_save_delivery_area_fee: {
        Args: {
          p_area_name: string
          p_fee_cents: number
          p_is_active?: boolean
        }
        Returns: string
      }
      admin_set_staff_account_status: {
        Args: { p_is_active: boolean; p_reason: string; p_user_id: string }
        Returns: Json
      }
      admin_set_store_delivery_area_exclusion: {
        Args: {
          p_delivery_area_fee_id: string
          p_excluded: boolean
          p_reason?: string
          p_store_id: string
        }
        Returns: boolean
      }
      admin_update_delivery_area_centre: {
        Args: {
          p_delivery_area_fee_id: string
          p_latitude: number
          p_longitude: number
        }
        Returns: boolean
      }
      admin_update_eft_bank_settings: {
        Args: {
          p_account_holder: string
          p_account_number: string
          p_account_type: string
          p_bank_name: string
          p_branch_code: string
          p_payment_instructions: string
        }
        Returns: boolean
      }
      admin_update_financial_settings: {
        Args: {
          p_driver_earning_cents: number
          p_service_fee_basis_points: number
        }
        Returns: boolean
      }
      admin_update_store_delivery_radius: {
        Args: { p_radius_km: number; p_store_id: string }
        Returns: boolean
      }
      admin_update_store_location: {
        Args: {
          p_latitude: number
          p_longitude: number
          p_reason?: string
          p_store_id: string
        }
        Returns: boolean
      }
      cancel_customer_order: {
        Args: { p_reason?: string; p_tracking_token: string }
        Returns: boolean
      }
      delivery_area_distance_km: {
        Args: {
          p_latitude_a: number
          p_latitude_b: number
          p_longitude_a: number
          p_longitude_b: number
        }
        Returns: number
      }
      driver_accept_delivery: { Args: { p_order_id: string }; Returns: boolean }
      driver_get_workspace: { Args: Record<PropertyKey, never>; Returns: Json }
      driver_set_availability: {
        Args: { p_is_available: boolean }
        Returns: boolean
      }
      driver_update_delivery_status: {
        Args: { p_new_status: string; p_note?: string; p_order_id: string }
        Returns: boolean
      }
      driver_verify_delivery_pin: {
        Args: { p_order_id: string; p_pin: string }
        Returns: boolean
      }
      get_checkout_fee_quote: {
        Args: { p_area: string; p_subtotal_cents: number }
        Returns: Json
      }
      get_customer_order_status: {
        Args: { p_tracking_token: string }
        Returns: Json
      }
      get_daily_best_sellers: {
        Args: { p_delivery_area_key: string; p_limit?: number }
        Returns: {
          product_id: string
          units_sold: number
        }[]
      }
      get_delivery_fee_for_area: { Args: { p_area: string }; Returns: Json }
      get_my_customer_notifications: {
        Args: Record<PropertyKey, never>
        Returns: Json
      }
      get_my_customer_orders: {
        Args: Record<PropertyKey, never>
        Returns: Json
      }
      get_my_customer_profile: {
        Args: Record<PropertyKey, never>
        Returns: Json
      }
      get_public_eft_bank_details: {
        Args: Record<PropertyKey, never>
        Returns: Json
      }
      get_store_service_area_availability: {
        Args: { p_area: string }
        Returns: {
          is_available: boolean
          store_id: string
        }[]
      }
      is_customer_account: {
        Args: Record<PropertyKey, never>
        Returns: boolean
      }
      merchant_get_notifications: {
        Args: Record<PropertyKey, never>
        Returns: Json
      }
      merchant_get_orders: { Args: Record<PropertyKey, never>; Returns: Json }
      merchant_get_store_orders: { Args: { p_store_id: string }; Returns: Json }
      merchant_get_store_service_areas: {
        Args: { p_store_id: string }
        Returns: Json
      }
      merchant_is_approved: {
        Args: { p_merchant_id: string }
        Returns: boolean
      }
      merchant_mark_notification_read: {
        Args: { p_notification_id: string }
        Returns: boolean
      }
      merchant_owns_store: { Args: { p_store_id: string }; Returns: boolean }
      merchant_request_service_area: {
        Args: { p_delivery_area_fee_id: string; p_store_id: string }
        Returns: string
      }
      merchant_suspend_service_area: {
        Args: {
          p_delivery_area_fee_id: string
          p_reason?: string
          p_store_id: string
        }
        Returns: boolean
      }
      merchant_update_order_status: {
        Args: { p_new_status: string; p_note?: string; p_order_id: string }
        Returns: boolean
      }
      merchant_update_store_location: {
        Args: { p_latitude: number; p_longitude: number; p_store_id: string }
        Returns: boolean
      }
      place_customer_order: {
        Args: {
          p_address_line: string
          p_customer_email: string
          p_customer_name: string
          p_customer_note?: string
          p_customer_phone: string
          p_delivery_area: string
          p_delivery_instructions: string
          p_items: Json
          p_latitude: number
          p_longitude: number
        }
        Returns: Json
      }
      place_customer_order_eft: {
        Args: {
          p_address_line: string
          p_customer_email: string
          p_customer_name: string
          p_customer_note?: string
          p_customer_phone: string
          p_delivery_area: string
          p_delivery_instructions: string
          p_items: Json
          p_latitude: number
          p_longitude: number
        }
        Returns: Json
      }
      resolve_delivery_area_fee_id: {
        Args: { p_area: string }
        Returns: string
      }
      review_merchant_application: {
        Args: {
          p_application_id: string
          p_decision: string
          p_review_notes?: string
        }
        Returns: string
      }
      save_my_customer_profile: {
        Args: {
          p_address_line?: string
          p_delivery_area?: string
          p_full_name: string
          p_gate_number?: string
          p_latitude?: number
          p_longitude?: number
          p_phone: string
        }
        Returns: Json
      }
      store_can_deliver_to_area: {
        Args: { p_area: string; p_store_id: string }
        Returns: boolean
      }
      store_delivery_area_eligibility: {
        Args: { p_delivery_area_fee_id: string; p_store_id: string }
        Returns: {
          coordinates_configured: boolean
          distance_km: number
          is_eligible: boolean
          is_excluded: boolean
        }[]
      }
    }
    Enums: {
      account_role:
        | "customer"
        | "merchant_owner"
        | "merchant_staff"
        | "driver"
        | "admin"
      order_status:
        | "pending_payment"
        | "placed"
        | "accepted"
        | "preparing"
        | "ready_for_pickup"
        | "assigned"
        | "picked_up"
        | "in_transit"
        | "delivered"
        | "cancelled"
        | "failed"
      payment_status:
        | "pending"
        | "authorized"
        | "paid"
        | "failed"
        | "refunded"
        | "partially_refunded"
    }
    CompositeTypes: {
      [_ in never]: never
    }
  }
}

type DatabaseWithoutInternals = Omit<Database, "__InternalSupabase">

type DefaultSchema = DatabaseWithoutInternals[Extract<keyof Database, "public">]

export type Tables<
  DefaultSchemaTableNameOrOptions extends
    | keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
        DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
      DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])[TableName] extends {
      Row: infer R
    }
    ? R
    : never
  : DefaultSchemaTableNameOrOptions extends keyof (DefaultSchema["Tables"] &
        DefaultSchema["Views"])
    ? (DefaultSchema["Tables"] &
        DefaultSchema["Views"])[DefaultSchemaTableNameOrOptions] extends {
        Row: infer R
      }
      ? R
      : never
    : never

export type TablesInsert<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Insert: infer I
    }
    ? I
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Insert: infer I
      }
      ? I
      : never
    : never

export type TablesUpdate<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Update: infer U
    }
    ? U
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Update: infer U
      }
      ? U
      : never
    : never

export type Enums<
  DefaultSchemaEnumNameOrOptions extends
    | keyof DefaultSchema["Enums"]
    | { schema: keyof DatabaseWithoutInternals },
  EnumName extends (DefaultSchemaEnumNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"]
    : never) = never,
> = DefaultSchemaEnumNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"][EnumName]
  : DefaultSchemaEnumNameOrOptions extends keyof DefaultSchema["Enums"]
    ? DefaultSchema["Enums"][DefaultSchemaEnumNameOrOptions]
    : never

export type CompositeTypes<
  PublicCompositeTypeNameOrOptions extends
    | keyof DefaultSchema["CompositeTypes"]
    | { schema: keyof DatabaseWithoutInternals },
  CompositeTypeName extends (PublicCompositeTypeNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"]
    : never) = never,
> = PublicCompositeTypeNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"][CompositeTypeName]
  : PublicCompositeTypeNameOrOptions extends keyof DefaultSchema["CompositeTypes"]
    ? DefaultSchema["CompositeTypes"][PublicCompositeTypeNameOrOptions]
    : never

export const Constants = {
  private: {
    Enums: {},
  },
  public: {
    Enums: {
      account_role: [
        "customer",
        "merchant_owner",
        "merchant_staff",
        "driver",
        "admin",
      ],
      order_status: [
        "pending_payment",
        "placed",
        "accepted",
        "preparing",
        "ready_for_pickup",
        "assigned",
        "picked_up",
        "in_transit",
        "delivered",
        "cancelled",
        "failed",
      ],
      payment_status: [
        "pending",
        "authorized",
        "paid",
        "failed",
        "refunded",
        "partially_refunded",
      ],
    },
  },
} as const
