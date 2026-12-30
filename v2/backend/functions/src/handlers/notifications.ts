import type { DocumentReference, Firestore } from "firebase-admin/firestore";
import type { Message, Messaging } from "firebase-admin/messaging";
import { BALANCE_REQUESTS } from "../config";

export interface PushResult {
  recipientCount: number;
  tokenCount: number;
  successCount: number;
  failureCount: number;
  staleTokenDeleteCount: number;
}

const STALE_CODES = new Set([
  "messaging/registration-token-not-registered",
  "messaging/invalid-registration-token",
]);

/**
 * Send the FCM push for a new household notification to every other member's
 * devices (or only to `recipientId`), and delete tokens FCM reports as dead.
 */
export async function sendNotificationPush(
  db: Firestore,
  messaging: Pick<Messaging, "sendEach">,
  notificationId: string,
  data: Record<string, unknown>,
): Promise<PushResult | null> {
  const homeId = typeof data.homeId === "string" ? data.homeId : "";
  const createdBy = typeof data.createdBy === "string" ? data.createdBy : "";
  if (!homeId || !createdBy) return null;

  const homeSnap = await db.collection("homes").doc(homeId).get();
  if (!homeSnap.exists) return null;
  const memberIds = ((homeSnap.data()?.memberIds ?? []) as unknown[]).map(String);
  // A notification for one member (a report is ready, D-033) goes only to them.
  const recipientId = typeof data.recipientId === "string" ? data.recipientId : "";
  const recipients = recipientId
    ? memberIds.filter((uid) => uid === recipientId)
    : memberIds.filter((uid) => uid && uid !== createdBy);
  const empty = { recipientCount: recipients.length, tokenCount: 0, successCount: 0, failureCount: 0, staleTokenDeleteCount: 0 };
  if (recipients.length === 0) return empty;

  const targets: { token: string; ref: DocumentReference; nativeActions: boolean }[] = [];
  await Promise.all(
    recipients.map(async (uid) => {
      const tokens = await db.collection("users").doc(uid).collection("fcmTokens").get();
      for (const doc of tokens.docs) {
        const d = doc.data();
        const token = (d.token as string | undefined) || doc.id;
        // Android builds that build the balance-request notification themselves say so (D-036).
        if (token) targets.push({ token, ref: doc.ref, nativeActions: d.platform === "android" && d.balanceActions === true });
      }
    }),
  );
  if (targets.length === 0) return empty;

  const type = typeof data.type === "string" ? data.type : "notification";
  const transactionId = typeof data.transactionId === "string" ? data.transactionId : "";
  const reportId = typeof data.reportId === "string" ? data.reportId : "";
  const balanceRequest = type === "balance_request";
  const route = balanceRequest
    ? "/accounts"
    : reportId
      ? `/reports/${reportId}`
      : transactionId && type !== "transaction_deleted"
        ? `/edit-transaction/${transactionId}`
        : "/dashboard";
  const body = typeof data.message === "string" && data.message ? data.message : "New activity in your home";
  const title = typeof data.title === "string" && data.title ? data.title : "Track Expense";
  const payload = { notificationId, type, transactionId, reportId, route, homeId };

  const messages: Message[] = targets.map((t) => {
    // A balance request (D-036) to an Android phone that can act on it is
    // data-only and high priority: the phone builds the notification itself,
    // with an Update button, from what it has saved. Every other device gets
    // an ordinary notification that opens Balances.
    if (balanceRequest && t.nativeActions) {
      return {
        token: t.token,
        data: {
          ...payload,
          recipientId,
          fromName: typeof data.createdByName === "string" ? data.createdByName.slice(0, BALANCE_REQUESTS.maxNameChars) : "",
        },
        android: { priority: "high", ttl: BALANCE_REQUESTS.ttlHours * 3_600_000 },
      };
    }
    return { token: t.token, notification: { title, body }, data: payload };
  });
  const response = await messaging.sendEach(messages);

  const stale: Promise<unknown>[] = [];
  response.responses.forEach((r, i) => {
    if (!r.success && r.error && STALE_CODES.has(r.error.code)) stale.push(targets[i].ref.delete());
  });
  await Promise.all(stale);

  return {
    recipientCount: recipients.length,
    tokenCount: targets.length,
    successCount: response.successCount,
    failureCount: response.failureCount,
    staleTokenDeleteCount: stale.length,
  };
}
