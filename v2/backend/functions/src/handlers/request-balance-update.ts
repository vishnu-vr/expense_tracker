import { FieldValue, Firestore } from "firebase-admin/firestore";
import { HttpsError } from "firebase-functions/v2/https";
import { AI_USAGE, BALANCE_REQUESTS } from "../config";
import { countOf } from "../core/ai-usage";
import { toLocalDay } from "../core/dates";
import { resolveHome } from "../data/home";

export interface RequestBalanceUpdateResult {
  notificationId: string;
}

const UID = /^[A-Za-z0-9_-]{1,128}$/;

/**
 * A member asks another member of the same home to update their account
 * balances (D-036). Writes a `balance_request` notification for the other
 * member; the push it triggers lets their phone send its own, already
 * approved balance enquiries after a tap there. The caller chooses nothing
 * but the member: no number, text or account passes through the server, and
 * `accounts` is not read here (D-035 stands).
 *
 * At most `BALANCE_REQUESTS.dailyPerUser` requests per caller per India-time
 * day and one every `minGapSeconds` (`aiRateLimits/{day}_{uid}`, server only).
 */
export async function requestBalanceUpdateHandler(
  db: Firestore,
  uid: string,
  data: unknown,
  now: Date = new Date(),
): Promise<RequestBalanceUpdateResult> {
  const targetUid = (data as { targetUid?: unknown } | null)?.targetUid;
  if (typeof targetUid !== "string" || !UID.test(targetUid)) {
    throw new HttpsError("invalid-argument", "Missing targetUid.");
  }
  if (targetUid === uid) throw new HttpsError("invalid-argument", "You cannot ask yourself.");

  const home = await resolveHome(db, uid);
  if (!home.memberIds.includes(targetUid)) {
    throw new HttpsError("permission-denied", "That person is not in your household.");
  }

  // Counted before anything is written, so the limit also holds under retries.
  const day = toLocalDay(now, AI_USAGE.timeZone);
  const limitRef = db.collection("aiRateLimits").doc(`${day}_${uid}`);
  await db.runTransaction(async (t) => {
    const snap = await t.get(limitRef);
    const calls = countOf(snap.get("balanceRequests"));
    if (calls >= BALANCE_REQUESTS.dailyPerUser) {
      throw new HttpsError("resource-exhausted", `You can ask ${BALANCE_REQUESTS.dailyPerUser} times a day. Try again tomorrow.`);
    }
    const last = countOf(snap.get("balanceRequestAtMs"));
    if (last > 0 && now.getTime() - last < BALANCE_REQUESTS.minGapSeconds * 1000) {
      throw new HttpsError("resource-exhausted", "You just asked. Give it a minute.");
    }
    t.set(
      limitRef,
      { day, uid, balanceRequests: calls + 1, balanceRequestAtMs: now.getTime(), updatedAt: FieldValue.serverTimestamp() },
      { merge: true },
    );
  });

  const userSnap = await db.collection("users").doc(uid).get();
  const rawName = userSnap.get("name");
  const name = (typeof rawName === "string" ? rawName.trim() : "").slice(0, BALANCE_REQUESTS.maxNameChars) || "Someone in your household";

  const ref = await db.collection("notifications").add({
    type: "balance_request",
    title: "Update balances?",
    message: `${name} asks you to update your account balances.`,
    recipientId: targetUid,
    homeId: home.homeId,
    createdBy: uid,
    createdByName: name,
    createdAt: FieldValue.serverTimestamp(),
    readBy: [],
  });
  return { notificationId: ref.id };
}
