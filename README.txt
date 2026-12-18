VUKA EATS / LOCAL MARKET DRIVER ONBOARDING PROTOTYPE

Files
- driver-register.html: standalone responsive driver-interest form using the existing green, ivory, orange and charcoal palette.
- homepage-link-snippet.html: link to add to the existing homepage.
- driver-onboarding-migration.sql: proposed database extension for a future authenticated backend.

Add to GitHub
1. Open https://github.com/ThusoCollins/Vuka-Eats
2. Select Add file > Upload files.
3. Upload driver-register.html to the repository root (the same folder as index.html).
4. Open index.html using the GitHub editor.
5. Find the existing merchant banner link:
   <a href="merchant.html#onboarding" class="light-button">Become a merchant</a>
6. Add the following link immediately after it:
   <a href="driver-register.html" class="light-button">Become a driver</a>
7. Commit the changes to the main branch. GitHub Pages should publish the page at:
   https://thusocollins.github.io/Vuka-Eats/driver-register.html

Current limitation
This is a front-end demonstration only. The form validates entries and displays a local preview. It does not submit, store, or upload applicant information. Do not collect identity numbers or documents until authentication, private storage, server-side validation and admin-only review permissions are implemented.

Database migration
Review driver-onboarding-migration.sql before applying it to the PostgreSQL database. It is an extension to the supplied starting schema, not a complete production migration. Configure row-level security and private object-storage policies before enabling real applications.
