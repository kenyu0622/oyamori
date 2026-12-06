export type Json = string | number | boolean | null | { [key: string]: Json | undefined } | Json[];

export type Database = {
  public: {
    Tables: {
      activities: {
        Row: {
          care_recipient_id: string | null;
          created_at: string;
          duration_minutes: number | null;
          family_id: string;
          id: string;
          kind: Database["public"]["Enums"]["activity_kind"];
          member_id: string;
          note: string | null;
          occurred_at: string;
          recorded_by: string | null;
          recorded_by_member_id: string | null;
        };
        ComputedFields: never;
        Insert: {
          care_recipient_id?: string | null;
          created_at?: string;
          duration_minutes?: number | null;
          family_id: string;
          id?: string;
          kind: Database["public"]["Enums"]["activity_kind"];
          member_id: string;
          note?: string | null;
          occurred_at?: string;
          recorded_by?: string | null;
          recorded_by_member_id?: string | null;
        };
        Update: {
          care_recipient_id?: string | null;
          created_at?: string;
          duration_minutes?: number | null;
          family_id?: string;
          id?: string;
          kind?: Database["public"]["Enums"]["activity_kind"];
          member_id?: string;
          note?: string | null;
          occurred_at?: string;
          recorded_by?: string | null;
          recorded_by_member_id?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: "activities_care_recipient_id_family_id_fkey";
            columns: ["care_recipient_id", "family_id"];
            isOneToOne: false;
            referencedRelation: "care_recipients";
            referencedColumns: ["id", "family_id"];
          },
          {
            foreignKeyName: "activities_family_id_fkey";
            columns: ["family_id"];
            isOneToOne: false;
            referencedRelation: "families";
            referencedColumns: ["id"];
          },
          {
            foreignKeyName: "activities_member_id_family_id_fkey";
            columns: ["member_id", "family_id"];
            isOneToOne: false;
            referencedRelation: "family_members";
            referencedColumns: ["id", "family_id"];
          },
          {
            foreignKeyName: "activities_recorded_by_fkey";
            columns: ["recorded_by"];
            isOneToOne: false;
            referencedRelation: "profiles";
            referencedColumns: ["id"];
          },
          {
            foreignKeyName: "activities_recorded_by_member_id_family_id_fkey";
            columns: ["recorded_by_member_id", "family_id"];
            isOneToOne: false;
            referencedRelation: "family_members";
            referencedColumns: ["id", "family_id"];
          },
        ];
      };
      care_contacts: {
        Row: {
          care_recipient_id: string | null;
          created_at: string;
          family_id: string;
          id: string;
          name: string;
          notes: string | null;
          phone: string | null;
          role: string;
        };
        ComputedFields: never;
        Insert: {
          care_recipient_id?: string | null;
          created_at?: string;
          family_id: string;
          id?: string;
          name: string;
          notes?: string | null;
          phone?: string | null;
          role: string;
        };
        Update: {
          care_recipient_id?: string | null;
          created_at?: string;
          family_id?: string;
          id?: string;
          name?: string;
          notes?: string | null;
          phone?: string | null;
          role?: string;
        };
        Relationships: [
          {
            foreignKeyName: "care_contacts_care_recipient_id_family_id_fkey";
            columns: ["care_recipient_id", "family_id"];
            isOneToOne: false;
            referencedRelation: "care_recipients";
            referencedColumns: ["id", "family_id"];
          },
          {
            foreignKeyName: "care_contacts_family_id_fkey";
            columns: ["family_id"];
            isOneToOne: false;
            referencedRelation: "families";
            referencedColumns: ["id"];
          },
        ];
      };
      care_recipients: {
        Row: {
          care_level: string | null;
          created_at: string;
          family_id: string;
          id: string;
          name: string;
          notes: string | null;
        };
        ComputedFields: never;
        Insert: {
          care_level?: string | null;
          created_at?: string;
          family_id: string;
          id?: string;
          name: string;
          notes?: string | null;
        };
        Update: {
          care_level?: string | null;
          created_at?: string;
          family_id?: string;
          id?: string;
          name?: string;
          notes?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: "care_recipients_family_id_fkey";
            columns: ["family_id"];
            isOneToOne: false;
            referencedRelation: "families";
            referencedColumns: ["id"];
          },
        ];
      };
      expense_shares: {
        Row: {
          amount: number;
          expense_id: string;
          family_id: string;
          member_id: string;
        };
        ComputedFields: never;
        Insert: {
          amount: number;
          expense_id: string;
          family_id: string;
          member_id: string;
        };
        Update: {
          amount?: number;
          expense_id?: string;
          family_id?: string;
          member_id?: string;
        };
        Relationships: [
          {
            foreignKeyName: "expense_shares_expense_id_family_id_fkey";
            columns: ["expense_id", "family_id"];
            isOneToOne: false;
            referencedRelation: "expenses";
            referencedColumns: ["id", "family_id"];
          },
          {
            foreignKeyName: "expense_shares_member_id_family_id_fkey";
            columns: ["member_id", "family_id"];
            isOneToOne: false;
            referencedRelation: "family_members";
            referencedColumns: ["id", "family_id"];
          },
        ];
      };
      expenses: {
        Row: {
          amount: number;
          care_recipient_id: string | null;
          category: string | null;
          created_at: string;
          deleted_at: string | null;
          deleted_by: string | null;
          family_id: string;
          funding: Database["public"]["Enums"]["expense_funding"];
          id: string;
          note: string | null;
          paid_by_member_id: string;
          recorded_by: string | null;
          recorded_by_member_id: string | null;
          refunded_at: string | null;
          refunded_by: string | null;
          spent_on: string;
          updated_at: string;
        };
        ComputedFields: never;
        Insert: {
          amount: number;
          care_recipient_id?: string | null;
          category?: string | null;
          created_at?: string;
          deleted_at?: string | null;
          deleted_by?: string | null;
          family_id: string;
          funding: Database["public"]["Enums"]["expense_funding"];
          id?: string;
          note?: string | null;
          paid_by_member_id: string;
          recorded_by?: string | null;
          recorded_by_member_id?: string | null;
          refunded_at?: string | null;
          refunded_by?: string | null;
          spent_on?: string;
          updated_at?: string;
        };
        Update: {
          amount?: number;
          care_recipient_id?: string | null;
          category?: string | null;
          created_at?: string;
          deleted_at?: string | null;
          deleted_by?: string | null;
          family_id?: string;
          funding?: Database["public"]["Enums"]["expense_funding"];
          id?: string;
          note?: string | null;
          paid_by_member_id?: string;
          recorded_by?: string | null;
          recorded_by_member_id?: string | null;
          refunded_at?: string | null;
          refunded_by?: string | null;
          spent_on?: string;
          updated_at?: string;
        };
        Relationships: [
          {
            foreignKeyName: "expenses_care_recipient_id_family_id_fkey";
            columns: ["care_recipient_id", "family_id"];
            isOneToOne: false;
            referencedRelation: "care_recipients";
            referencedColumns: ["id", "family_id"];
          },
          {
            foreignKeyName: "expenses_deleted_by_fkey";
            columns: ["deleted_by"];
            isOneToOne: false;
            referencedRelation: "profiles";
            referencedColumns: ["id"];
          },
          {
            foreignKeyName: "expenses_family_id_fkey";
            columns: ["family_id"];
            isOneToOne: false;
            referencedRelation: "families";
            referencedColumns: ["id"];
          },
          {
            foreignKeyName: "expenses_paid_by_member_id_family_id_fkey";
            columns: ["paid_by_member_id", "family_id"];
            isOneToOne: false;
            referencedRelation: "family_members";
            referencedColumns: ["id", "family_id"];
          },
          {
            foreignKeyName: "expenses_recorded_by_fkey";
            columns: ["recorded_by"];
            isOneToOne: false;
            referencedRelation: "profiles";
            referencedColumns: ["id"];
          },
          {
            foreignKeyName: "expenses_recorded_by_member_id_family_id_fkey";
            columns: ["recorded_by_member_id", "family_id"];
            isOneToOne: false;
            referencedRelation: "family_members";
            referencedColumns: ["id", "family_id"];
          },
          {
            foreignKeyName: "expenses_refunded_by_fkey";
            columns: ["refunded_by"];
            isOneToOne: false;
            referencedRelation: "profiles";
            referencedColumns: ["id"];
          },
        ];
      };
      families: {
        Row: {
          created_at: string;
          created_by: string | null;
          id: string;
          name: string;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string;
          created_by?: string | null;
          id?: string;
          name: string;
        };
        Update: {
          created_at?: string;
          created_by?: string | null;
          id?: string;
          name?: string;
        };
        Relationships: [
          {
            foreignKeyName: "families_created_by_fkey";
            columns: ["created_by"];
            isOneToOne: false;
            referencedRelation: "profiles";
            referencedColumns: ["id"];
          },
        ];
      };
      family_audit_logs: {
        Row: {
          action: string;
          actor_member_id: string | null;
          actor_name: string;
          created_at: string;
          details: NonNullable<Json>;
          family_id: string;
          id: number;
          target_member_id: string | null;
          target_name: string | null;
        };
        ComputedFields: never;
        Insert: {
          action: string;
          actor_member_id?: string | null;
          actor_name: string;
          created_at?: string;
          details?: NonNullable<Json>;
          family_id: string;
          id?: never;
          target_member_id?: string | null;
          target_name?: string | null;
        };
        Update: {
          action?: string;
          actor_member_id?: string | null;
          actor_name?: string;
          created_at?: string;
          details?: NonNullable<Json>;
          family_id?: string;
          id?: never;
          target_member_id?: string | null;
          target_name?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: "family_audit_logs_actor_member_id_family_id_fkey";
            columns: ["actor_member_id", "family_id"];
            isOneToOne: false;
            referencedRelation: "family_members";
            referencedColumns: ["id", "family_id"];
          },
          {
            foreignKeyName: "family_audit_logs_family_id_fkey";
            columns: ["family_id"];
            isOneToOne: false;
            referencedRelation: "families";
            referencedColumns: ["id"];
          },
          {
            foreignKeyName: "family_audit_logs_target_member_id_family_id_fkey";
            columns: ["target_member_id", "family_id"];
            isOneToOne: false;
            referencedRelation: "family_members";
            referencedColumns: ["id", "family_id"];
          },
        ];
      };
      family_invites: {
        Row: {
          created_at: string;
          created_by: string | null;
          email: string | null;
          expires_at: string;
          family_id: string;
          member_id: string | null;
          token: string;
          used_at: string | null;
          used_by: string | null;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string;
          created_by?: string | null;
          email?: string | null;
          expires_at?: string;
          family_id: string;
          member_id?: string | null;
          token?: string;
          used_at?: string | null;
          used_by?: string | null;
        };
        Update: {
          created_at?: string;
          created_by?: string | null;
          email?: string | null;
          expires_at?: string;
          family_id?: string;
          member_id?: string | null;
          token?: string;
          used_at?: string | null;
          used_by?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: "family_invites_created_by_fkey";
            columns: ["created_by"];
            isOneToOne: false;
            referencedRelation: "profiles";
            referencedColumns: ["id"];
          },
          {
            foreignKeyName: "family_invites_family_id_fkey";
            columns: ["family_id"];
            isOneToOne: false;
            referencedRelation: "families";
            referencedColumns: ["id"];
          },
          {
            foreignKeyName: "family_invites_member_id_family_id_fkey";
            columns: ["member_id", "family_id"];
            isOneToOne: false;
            referencedRelation: "family_members";
            referencedColumns: ["id", "family_id"];
          },
          {
            foreignKeyName: "family_invites_used_by_fkey";
            columns: ["used_by"];
            isOneToOne: false;
            referencedRelation: "profiles";
            referencedColumns: ["id"];
          },
        ];
      };
      family_members: {
        Row: {
          display_name: string;
          family_id: string;
          id: string;
          joined_at: string;
          role: Database["public"]["Enums"]["member_role"];
          share_weight: number;
          user_id: string | null;
        };
        ComputedFields: never;
        Insert: {
          display_name: string;
          family_id: string;
          id?: string;
          joined_at?: string;
          role?: Database["public"]["Enums"]["member_role"];
          share_weight?: number;
          user_id?: string | null;
        };
        Update: {
          display_name?: string;
          family_id?: string;
          id?: string;
          joined_at?: string;
          role?: Database["public"]["Enums"]["member_role"];
          share_weight?: number;
          user_id?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: "family_members_family_id_fkey";
            columns: ["family_id"];
            isOneToOne: false;
            referencedRelation: "families";
            referencedColumns: ["id"];
          },
          {
            foreignKeyName: "family_members_user_id_fkey";
            columns: ["user_id"];
            isOneToOne: false;
            referencedRelation: "profiles";
            referencedColumns: ["id"];
          },
        ];
      };
      notification_outbox: {
        Row: {
          attempts: number;
          created_at: string;
          family_id: string | null;
          id: number;
          kind: Database["public"]["Enums"]["notification_kind"];
          last_error: string | null;
          payload: NonNullable<Json>;
          recipient_email: string | null;
          recipient_user_id: string | null;
          send_after: string;
          sent_at: string | null;
        };
        ComputedFields: never;
        Insert: {
          attempts?: number;
          created_at?: string;
          family_id?: string | null;
          id?: never;
          kind: Database["public"]["Enums"]["notification_kind"];
          last_error?: string | null;
          payload?: NonNullable<Json>;
          recipient_email?: string | null;
          recipient_user_id?: string | null;
          send_after?: string;
          sent_at?: string | null;
        };
        Update: {
          attempts?: number;
          created_at?: string;
          family_id?: string | null;
          id?: never;
          kind?: Database["public"]["Enums"]["notification_kind"];
          last_error?: string | null;
          payload?: NonNullable<Json>;
          recipient_email?: string | null;
          recipient_user_id?: string | null;
          send_after?: string;
          sent_at?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: "notification_outbox_family_id_fkey";
            columns: ["family_id"];
            isOneToOne: false;
            referencedRelation: "families";
            referencedColumns: ["id"];
          },
          {
            foreignKeyName: "notification_outbox_recipient_user_id_fkey";
            columns: ["recipient_user_id"];
            isOneToOne: false;
            referencedRelation: "profiles";
            referencedColumns: ["id"];
          },
        ];
      };
      notification_preferences: {
        Row: {
          enabled: boolean;
          kind: Database["public"]["Enums"]["notification_kind"];
          updated_at: string;
          user_id: string;
        };
        ComputedFields: never;
        Insert: {
          enabled: boolean;
          kind: Database["public"]["Enums"]["notification_kind"];
          updated_at?: string;
          user_id: string;
        };
        Update: {
          enabled?: boolean;
          kind?: Database["public"]["Enums"]["notification_kind"];
          updated_at?: string;
          user_id?: string;
        };
        Relationships: [
          {
            foreignKeyName: "notification_preferences_user_id_fkey";
            columns: ["user_id"];
            isOneToOne: false;
            referencedRelation: "profiles";
            referencedColumns: ["id"];
          },
        ];
      };
      ownership_claims: {
        Row: {
          claimant_member_id: string;
          completed_at: string | null;
          created_at: string;
          family_id: string;
          id: string;
          owner_member_id: string;
          rejected_at: string | null;
          rejected_by: string | null;
          withdrawn_at: string | null;
        };
        ComputedFields: never;
        Insert: {
          claimant_member_id: string;
          completed_at?: string | null;
          created_at?: string;
          family_id: string;
          id?: string;
          owner_member_id: string;
          rejected_at?: string | null;
          rejected_by?: string | null;
          withdrawn_at?: string | null;
        };
        Update: {
          claimant_member_id?: string;
          completed_at?: string | null;
          created_at?: string;
          family_id?: string;
          id?: string;
          owner_member_id?: string;
          rejected_at?: string | null;
          rejected_by?: string | null;
          withdrawn_at?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: "ownership_claims_claimant_member_id_family_id_fkey";
            columns: ["claimant_member_id", "family_id"];
            isOneToOne: false;
            referencedRelation: "family_members";
            referencedColumns: ["id", "family_id"];
          },
          {
            foreignKeyName: "ownership_claims_family_id_fkey";
            columns: ["family_id"];
            isOneToOne: false;
            referencedRelation: "families";
            referencedColumns: ["id"];
          },
          {
            foreignKeyName: "ownership_claims_owner_member_id_family_id_fkey";
            columns: ["owner_member_id", "family_id"];
            isOneToOne: false;
            referencedRelation: "family_members";
            referencedColumns: ["id", "family_id"];
          },
          {
            foreignKeyName: "ownership_claims_rejected_by_fkey";
            columns: ["rejected_by"];
            isOneToOne: false;
            referencedRelation: "profiles";
            referencedColumns: ["id"];
          },
        ];
      };
      profiles: {
        Row: {
          created_at: string;
          display_name: string;
          id: string;
          last_family_id: string | null;
          onboarded_at: string | null;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string;
          display_name: string;
          id: string;
          last_family_id?: string | null;
          onboarded_at?: string | null;
        };
        Update: {
          created_at?: string;
          display_name?: string;
          id?: string;
          last_family_id?: string | null;
          onboarded_at?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: "profiles_last_family_id_fkey";
            columns: ["last_family_id"];
            isOneToOne: false;
            referencedRelation: "families";
            referencedColumns: ["id"];
          },
        ];
      };
      settlements: {
        Row: {
          amount: number;
          cancelled_at: string | null;
          cancelled_by: string | null;
          confirmed_at: string | null;
          confirmed_by: string | null;
          created_at: string;
          family_id: string;
          from_member_id: string;
          id: string;
          note: string | null;
          paid_on: string;
          recorded_by: string | null;
          recorded_by_member_id: string | null;
          to_member_id: string;
        };
        ComputedFields: never;
        Insert: {
          amount: number;
          cancelled_at?: string | null;
          cancelled_by?: string | null;
          confirmed_at?: string | null;
          confirmed_by?: string | null;
          created_at?: string;
          family_id: string;
          from_member_id: string;
          id?: string;
          note?: string | null;
          paid_on?: string;
          recorded_by?: string | null;
          recorded_by_member_id?: string | null;
          to_member_id: string;
        };
        Update: {
          amount?: number;
          cancelled_at?: string | null;
          cancelled_by?: string | null;
          confirmed_at?: string | null;
          confirmed_by?: string | null;
          created_at?: string;
          family_id?: string;
          from_member_id?: string;
          id?: string;
          note?: string | null;
          paid_on?: string;
          recorded_by?: string | null;
          recorded_by_member_id?: string | null;
          to_member_id?: string;
        };
        Relationships: [
          {
            foreignKeyName: "settlements_cancelled_by_fkey";
            columns: ["cancelled_by"];
            isOneToOne: false;
            referencedRelation: "profiles";
            referencedColumns: ["id"];
          },
          {
            foreignKeyName: "settlements_confirmed_by_fkey";
            columns: ["confirmed_by"];
            isOneToOne: false;
            referencedRelation: "profiles";
            referencedColumns: ["id"];
          },
          {
            foreignKeyName: "settlements_family_id_fkey";
            columns: ["family_id"];
            isOneToOne: false;
            referencedRelation: "families";
            referencedColumns: ["id"];
          },
          {
            foreignKeyName: "settlements_from_member_id_family_id_fkey";
            columns: ["from_member_id", "family_id"];
            isOneToOne: false;
            referencedRelation: "family_members";
            referencedColumns: ["id", "family_id"];
          },
          {
            foreignKeyName: "settlements_recorded_by_fkey";
            columns: ["recorded_by"];
            isOneToOne: false;
            referencedRelation: "profiles";
            referencedColumns: ["id"];
          },
          {
            foreignKeyName: "settlements_recorded_by_member_id_family_id_fkey";
            columns: ["recorded_by_member_id", "family_id"];
            isOneToOne: false;
            referencedRelation: "family_members";
            referencedColumns: ["id", "family_id"];
          },
          {
            foreignKeyName: "settlements_to_member_id_family_id_fkey";
            columns: ["to_member_id", "family_id"];
            isOneToOne: false;
            referencedRelation: "family_members";
            referencedColumns: ["id", "family_id"];
          },
        ];
      };
      tasks: {
        Row: {
          assignee_member_id: string | null;
          created_at: string;
          created_by: string | null;
          done_at: string | null;
          due_on: string | null;
          family_id: string;
          id: string;
          title: string;
        };
        ComputedFields: never;
        Insert: {
          assignee_member_id?: string | null;
          created_at?: string;
          created_by?: string | null;
          done_at?: string | null;
          due_on?: string | null;
          family_id: string;
          id?: string;
          title: string;
        };
        Update: {
          assignee_member_id?: string | null;
          created_at?: string;
          created_by?: string | null;
          done_at?: string | null;
          due_on?: string | null;
          family_id?: string;
          id?: string;
          title?: string;
        };
        Relationships: [
          {
            foreignKeyName: "tasks_assignee_member_id_family_id_fkey";
            columns: ["assignee_member_id", "family_id"];
            isOneToOne: false;
            referencedRelation: "family_members";
            referencedColumns: ["id", "family_id"];
          },
          {
            foreignKeyName: "tasks_created_by_fkey";
            columns: ["created_by"];
            isOneToOne: false;
            referencedRelation: "profiles";
            referencedColumns: ["id"];
          },
          {
            foreignKeyName: "tasks_family_id_fkey";
            columns: ["family_id"];
            isOneToOne: false;
            referencedRelation: "families";
            referencedColumns: ["id"];
          },
        ];
      };
    };
    Views: {
      [_ in never]: never;
    };
    Functions: {
      accept_invite: { Args: { p_token: string }; Returns: string };
      add_placeholder_member: {
        Args: { p_display_name: string; p_family_id: string; p_share_weight?: number };
        Returns: string;
      };
      can_record_for: { Args: { p_member_id: string }; Returns: boolean };
      cancel_settlement: { Args: { p_settlement_id: string }; Returns: undefined };
      change_share_weight: {
        Args: { p_member_id: string; p_share_weight: number };
        Returns: undefined;
      };
      complete_ownership_claim: { Args: { p_claim_id: string }; Returns: string };
      confirm_settlement: { Args: { p_settlement_id: string }; Returns: undefined };
      create_expense: {
        Args: {
          p_amount: number;
          p_care_recipient_id?: string;
          p_category?: string;
          p_family_id: string;
          p_funding: Database["public"]["Enums"]["expense_funding"];
          p_note?: string;
          p_paid_by_member_id: string;
          p_shares?: Json;
          p_spent_on?: string;
        };
        Returns: string;
      };
      create_family: { Args: { p_name: string }; Returns: string };
      create_invite: {
        Args: { p_email?: string; p_family_id: string; p_member_id?: string };
        Returns: string;
      };
      delete_expense: { Args: { p_expense_id: string }; Returns: undefined };
      delete_family: { Args: { p_family_id: string }; Returns: undefined };
      family_monthly_summary: {
        Args: { p_family_id: string; p_month: string };
        Returns: {
          activity_count: number;
          advanced_amount: number;
          display_name: string;
          has_account: boolean;
          member_id: string;
          total_minutes: number;
        }[];
      };
      family_settlement: {
        Args: { p_family_id: string };
        Returns: {
          balance: number;
          display_name: string;
          has_account: boolean;
          member_id: string;
          paid: number;
          received: number;
          sent: number;
          share: number;
        }[];
      };
      finish_notification: { Args: { p_error?: string; p_id: number }; Returns: undefined };
      get_invite_preview: {
        Args: { p_token: string };
        Returns: {
          email_hint: string;
          family_name: string;
          inviter_name: string;
          member_name: string;
          status: string;
        }[];
      };
      is_family_member: { Args: { p_family_id: string }; Returns: boolean };
      is_family_owner: { Args: { p_family_id: string }; Returns: boolean };
      is_my_member: { Args: { p_member_id: string }; Returns: boolean };
      lease_notifications: {
        Args: { p_limit?: number };
        Returns: {
          attempts: number;
          email: string;
          family_id: string;
          id: number;
          kind: Database["public"]["Enums"]["notification_kind"];
          payload: Json;
        }[];
      };
      record_settlement: {
        Args: {
          p_amount: number;
          p_family_id: string;
          p_from_member_id: string;
          p_note?: string;
          p_paid_on?: string;
          p_to_member_id: string;
        };
        Returns: string;
      };
      reject_ownership_claim: { Args: { p_claim_id: string }; Returns: undefined };
      remove_member: {
        Args: { p_delete_records?: boolean; p_member_id: string };
        Returns: undefined;
      };
      rename_family: { Args: { p_family_id: string; p_name: string }; Returns: undefined };
      rename_member: { Args: { p_display_name: string; p_member_id: string }; Returns: undefined };
      request_ownership_claim: { Args: { p_family_id: string }; Returns: string };
      revoke_invite: { Args: { p_token: string }; Returns: undefined };
      set_advance_refunded: {
        Args: { p_expense_id: string; p_refunded: boolean };
        Returns: undefined;
      };
      transfer_ownership: { Args: { p_member_id: string }; Returns: undefined };
      update_expense: {
        Args: {
          p_amount: number;
          p_care_recipient_id?: string;
          p_category?: string;
          p_expense_id: string;
          p_funding: Database["public"]["Enums"]["expense_funding"];
          p_note?: string;
          p_paid_by_member_id: string;
          p_shares?: Json;
          p_spent_on?: string;
        };
        Returns: undefined;
      };
      withdraw_ownership_claim: { Args: { p_claim_id: string }; Returns: undefined };
    };
    Enums: {
      activity_kind: "visit" | "hospital" | "call" | "care_manager" | "paperwork" | "other";
      expense_funding: "parent_account" | "advance" | "split";
      member_role: "owner" | "member";
      notification_kind:
        | "invite"
        | "ownership_claim_requested"
        | "ownership_claim_result"
        | "expense_created"
        | "expense_changed"
        | "settlement_recorded"
        | "settlement_confirmed"
        | "settlement_cancelled"
        | "member_removed"
        | "records_deleted"
        | "weekly_digest";
    };
    CompositeTypes: {
      [_ in never]: never;
    };
  };
};

type DatabaseWithoutInternals = Omit<Database, "__InternalSupabase">;

type DefaultSchema = DatabaseWithoutInternals[Extract<keyof Database, "public">];

export type Tables<
  DefaultSchemaTableNameOrOptions extends
    | keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals;
  }
    ? keyof (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
        DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
      DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])[TableName] extends {
      Row: infer R;
    }
    ? R
    : never
  : DefaultSchemaTableNameOrOptions extends keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
    ? (DefaultSchema["Tables"] & DefaultSchema["Views"])[DefaultSchemaTableNameOrOptions] extends {
        Row: infer R;
      }
      ? R
      : never
    : never;

export type TablesInsert<
  DefaultSchemaTableNameOrOptions extends
    keyof DefaultSchema["Tables"] | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals;
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Insert: infer I;
    }
    ? I
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Insert: infer I;
      }
      ? I
      : never
    : never;

export type TablesUpdate<
  DefaultSchemaTableNameOrOptions extends
    keyof DefaultSchema["Tables"] | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals;
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Update: infer U;
    }
    ? U
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Update: infer U;
      }
      ? U
      : never
    : never;

export type Enums<
  DefaultSchemaEnumNameOrOptions extends
    keyof DefaultSchema["Enums"] | { schema: keyof DatabaseWithoutInternals },
  EnumName extends (DefaultSchemaEnumNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals;
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"]
    : never) = never,
> = DefaultSchemaEnumNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"][EnumName]
  : DefaultSchemaEnumNameOrOptions extends keyof DefaultSchema["Enums"]
    ? DefaultSchema["Enums"][DefaultSchemaEnumNameOrOptions]
    : never;

export type CompositeTypes<
  PublicCompositeTypeNameOrOptions extends
    keyof DefaultSchema["CompositeTypes"] | { schema: keyof DatabaseWithoutInternals },
  CompositeTypeName extends (PublicCompositeTypeNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals;
  }
    ? keyof DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"]
    : never) = never,
> = PublicCompositeTypeNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"][CompositeTypeName]
  : PublicCompositeTypeNameOrOptions extends keyof DefaultSchema["CompositeTypes"]
    ? DefaultSchema["CompositeTypes"][PublicCompositeTypeNameOrOptions]
    : never;

export const Constants = {
  public: {
    Enums: {
      activity_kind: ["visit", "hospital", "call", "care_manager", "paperwork", "other"],
      expense_funding: ["parent_account", "advance", "split"],
      member_role: ["owner", "member"],
      notification_kind: [
        "invite",
        "ownership_claim_requested",
        "ownership_claim_result",
        "expense_created",
        "expense_changed",
        "settlement_recorded",
        "settlement_confirmed",
        "settlement_cancelled",
        "member_removed",
        "records_deleted",
        "weekly_digest",
      ],
    },
  },
} as const;
