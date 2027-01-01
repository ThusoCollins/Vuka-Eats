const supabaseConfig = window.DASH_EXPRESS_SUPABASE_CONFIG;

if (!supabaseConfig?.url || !supabaseConfig?.key) {
    throw new Error('Dash Express Supabase configuration was not injected by the application build.');
}

window.vukaSupabase = window.supabase.createClient(
    supabaseConfig.url,
    supabaseConfig.key,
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
