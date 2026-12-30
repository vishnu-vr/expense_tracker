import { FieldValue, Firestore } from "firebase-admin/firestore";
import * as logger from "firebase-functions/logger";
import { HttpsError } from "firebase-functions/v2/https";

export interface LeaveHomeResult {
  homeId: string;
  /** New owner's uid when the caller owned the home and other members remain; otherwise null. */
  ownershipTransferredTo: string | null;
}

/**
 * Leave the caller's current home (clients cannot do this themselves: only
 * the owner may update a home doc). One transaction:
 *  - remove the caller from `memberIds` and clear `users/{uid}.homeId`;
 *  - if the caller was the owner and members remain, the first remaining
 *    member (in `memberIds` order) becomes the owner;
 *  - if nobody remains, the home and its data are left in place;
 *  - a stale pointer (home missing, or not listing the caller) is just cleared.
 * The caller's transactions stay with the household, unchanged. Their
 * account balances (D-035) do not: after the transaction, every account the
 * leaver owns in that home is deleted with its history.
 */
export async function leaveHomeHandler(db: Firestore, uid: string): Promise<LeaveHomeResult> {
  const userRef = db.collection("users").doc(uid);
  const result = await db.runTransaction(async (tx) => {
    const user = await tx.get(userRef);
    const homeId = user.data()?.homeId;
    if (typeof homeId !== "string" || !homeId) {
      throw new HttpsError("failed-precondition", "User does not belong to a home.");
    }
    const homeRef = db.collection("homes").doc(homeId);
    const home = await tx.get(homeRef);
    const memberIds: string[] = Array.isArray(home.data()?.memberIds) ? home.data()!.memberIds.map(String) : [];

    tx.update(userRef, { homeId: FieldValue.delete() });
    if (!home.exists || !memberIds.includes(uid)) {
      return { homeId, ownershipTransferredTo: null };
    }

    const remaining = memberIds.filter((id) => id !== uid);
    const newOwner = home.data()?.ownerId === uid && remaining.length > 0 ? remaining[0] : null;
    tx.update(homeRef, { memberIds: remaining, ...(newOwner ? { ownerId: newOwner } : {}) });
    return { homeId, ownershipTransferredTo: newOwner };
  });
  await deleteAccountsOf(db, result.homeId, uid);
  return result;
}

/**
 * Deletes every balance account [uid] owns in the home, with its history
 * (D-035), so balances do not stay behind in a home the member left. Also
 * runs for a stale pointer: nothing of theirs should remain readable there.
 * Best effort: the member has already left, so a failure here is logged
 * (ids only, never balances) and does not fail the call.
 */
export async function deleteAccountsOf(db: Firestore, homeId: string, uid: string): Promise<number> {
  try {
    const owned = await db.collection("homes").doc(homeId).collection("accounts").where("ownerId", "==", uid).get();
    for (const doc of owned.docs) await db.recursiveDelete(doc.ref);
    return owned.size;
  } catch (e) {
    logger.error("leaveHome: could not delete the leaver's accounts", { homeId, uid, error: (e as Error).message });
    return 0;
  }
}
