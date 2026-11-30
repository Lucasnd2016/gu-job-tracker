// Firebase settings for "Sign in with Google" (saved roles, saved searches, votes, schools and the
// optional resume-matching profile follow each person to any device). Free Firebase "Spark" plan.
// These values identify the Firebase project; they are meant to be public. What protects people's data
// is the Firestore security rules (each signed-in @georgetown.edu user can read/write only their own record).
// Leave as null to turn sign-in off; everything else keeps working in each person's browser.
window.FIREBASE_CONFIG = {
  apiKey: "AIzaSyDI3elTXk9gDW7mCfMDd0qJrC8CpFnJmlM",
  authDomain: "gu-job-tracker.firebaseapp.com",
  projectId: "gu-job-tracker",
  storageBucket: "gu-job-tracker.firebasestorage.app",
  messagingSenderId: "495395153595",
  appId: "1:495395153595:web:7512e8a4c30d996a9d6b9e"
};
