const user = { uid: "me", email: "you@example.com", getIdToken: async () => "" };
const signedOut = location.search.includes("out");
export const getAuth = () => ({ currentUser: signedOut ? null : user });
export const onAuthStateChanged = (_, f) => (setTimeout(() => f(signedOut ? null : user)), () => {});
export const signInWithEmailAndPassword = async () => {}, createUserWithEmailAndPassword = async () => {}, sendPasswordResetEmail = async () => {}, signOut = async () => {};
export const connectAuthEmulator = () => {};
