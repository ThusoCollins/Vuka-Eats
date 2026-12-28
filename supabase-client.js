const SUPABASE_URL = "https://agcsxakvhsxwftrmemyz.supabase.co";

const SUPABASE_PUBLISHABLE_KEY = "sb_publishable_bJztX0nP_DCN3GUqDHX9OA_aL856V68";

window.vukaSupabase = window.supabase.createClient(
    SUPABASE_URL,
    SUPABASE_PUBLISHABLE_KEY,
    {
        auth: {
            autoRefreshToken: true,
            persistSession: true,
            detectSessionInUrl: true
        }
    }
);

window.vukaAdminAccess = async function(session) {
    if (!session?.user?.id) return { authorized: false, reason: 'signed_out' };

    const { data, error } = await window.vukaSupabase
        .from('users')
        .select('role,full_name')
        .eq('id', session.user.id)
        .maybeSingle();

    if (error) return { authorized: false, reason: 'verification_error', error };
    if (data?.role !== 'admin') return { authorized: false, reason: 'not_admin' };

    return { authorized: true, profile: data };
};
