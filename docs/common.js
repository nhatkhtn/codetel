const { supabaseUrl, supabaseKey } = window.CODETEL_CONFIG;
const db = window.supabase.createClient(supabaseUrl, supabaseKey);
const $ = (id) => document.getElementById(id);
const TOOL_NAMES = { claude_code: "Claude Code", codex: "Codex", antigravity: "Antigravity", navigator: "NaviGator" };
const PAGE_SIZE = 1000;

function bindAuth(contentId, {
  onSignedIn,
  onSignedOut,
  emailRedirectTo = location.origin + location.pathname,
}) {
  $("login-form").addEventListener("submit", async (event) => {
    event.preventDefault();
    const status = $("login-status");
    status.textContent = "Sending…";
    const { error } = await db.auth.signInWithOtp({
      email: $("email").value.trim(),
      options: { shouldCreateUser: false, emailRedirectTo },
    });
    status.textContent = error ? `Could not send the link: ${error.message}` : "Check your email for the sign-in link.";
  });

  $("sign-out").addEventListener("click", () => db.auth.signOut());

  let signedIn = false;
  db.auth.onAuthStateChange((_event, session) => {
    if (session && !signedIn) {
      signedIn = true;
      $("login").hidden = true;
      $(contentId).hidden = false;
      $("sign-out").hidden = false;
      $("who").textContent = session.user.email ?? "";
      onSignedIn();
    } else if (!session) {
      signedIn = false;
      $("login").hidden = false;
      $(contentId).hidden = true;
      $("sign-out").hidden = true;
      $("who").textContent = "";
      onSignedOut?.();
    }
  });
}
