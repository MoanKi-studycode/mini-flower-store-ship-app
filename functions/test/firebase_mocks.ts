import type { Firestore } from 'firebase-admin/firestore';
import type { Messaging } from 'firebase-admin/messaging';
import * as logger from 'firebase-functions/logger';
import { vi } from 'vitest';
import {
  FAMILY_MEMBERS_COLLECTION,
  ORDERS_COLLECTION,
} from '../src/constants';
import type {
  FamilyMemberDocument,
  OrderDocument,
  TimestampLike,
} from '../src/types';

export interface MockFirestoreOptions {
  members?: Record<string, FamilyMemberDocument>;
  failMemberUpdateUids?: string[];
  failOrderUpdateIds?: string[];
}

export interface MockFirestoreHandle {
  db: Firestore;
  memberUpdates: Array<{ uid: string; payload: Record<string, unknown> }>;
  orderUpdates: Array<{ orderId: string; payload: Record<string, unknown> }>;
  getStoredMember: (uid: string) => FamilyMemberDocument | undefined;
  updateMemberSpy: ReturnType<typeof vi.fn>;
  updateOrderSpy: ReturnType<typeof vi.fn>;
  getMemberSpy: ReturnType<typeof vi.fn>;
  queryActiveMembersSpy: ReturnType<typeof vi.fn>;
}

export function createMockFirestore(
  options: MockFirestoreOptions = {},
): MockFirestoreHandle {
  const membersStore = new Map<string, FamilyMemberDocument>(
    Object.entries(options.members ?? {}).map(([uid, member]) => [
      uid,
      { ...member },
    ]),
  );
  const failMemberUpdateUids = new Set(options.failMemberUpdateUids ?? []);
  const failOrderUpdateIds = new Set(options.failOrderUpdateIds ?? []);

  const memberUpdates: Array<{ uid: string; payload: Record<string, unknown> }> =
    [];
  const orderUpdates: Array<{
    orderId: string;
    payload: Record<string, unknown>;
  }> = [];

  const updateMemberSpy = vi.fn(
    async (uid: string, payload: Record<string, unknown>) => {
      if (failMemberUpdateUids.has(uid)) {
        throw new Error(`Simulated member update failure for ${uid}`);
      }
      memberUpdates.push({ uid, payload });
      const existing = membersStore.get(uid);
      if (existing) {
        membersStore.set(uid, { ...existing, ...payload });
      }
    },
  );

  const updateOrderSpy = vi.fn(
    async (orderId: string, payload: Record<string, unknown>) => {
      if (failOrderUpdateIds.has(orderId)) {
        throw new Error(`Simulated order update failure for ${orderId}`);
      }
      orderUpdates.push({ orderId, payload });
    },
  );

  const getMemberSpy = vi.fn(async (uid: string) => {
    const data = membersStore.get(uid);
    return {
      id: uid,
      exists: data !== undefined,
      data: () => data,
    };
  });

  const queryActiveMembersSpy = vi.fn(async () => {
    const docs = Array.from(membersStore.entries())
      .filter(([, member]) => member.isActive === true)
      .map(([uid, member]) => ({
        id: uid,
        exists: true,
        data: () => member,
      }));
    return { docs };
  });

  const db = {
    collection: vi.fn((collectionName: string) => {
      if (collectionName === FAMILY_MEMBERS_COLLECTION) {
        return {
          doc: vi.fn((uid: string) => ({
            get: () => getMemberSpy(uid),
            update: (payload: Record<string, unknown>) =>
              updateMemberSpy(uid, payload),
          })),
          where: vi.fn((field: string, op: string, value: unknown) => {
            if (field === 'isActive' && op === '==' && value === true) {
              return { get: () => queryActiveMembersSpy() };
            }
            throw new Error(
              `Unexpected family_members query: ${field} ${op} ${String(value)}`,
            );
          }),
        };
      }

      if (collectionName === ORDERS_COLLECTION) {
        return {
          doc: vi.fn((orderId: string) => ({
            update: (payload: Record<string, unknown>) =>
              updateOrderSpy(orderId, payload),
          })),
        };
      }

      throw new Error(`Unexpected collection access: ${collectionName}`);
    }),
  } as unknown as Firestore;

  return {
    db,
    memberUpdates,
    orderUpdates,
    getStoredMember: (uid: string) => {
      const member = membersStore.get(uid);
      return member ? { ...member } : undefined;
    },
    updateMemberSpy,
    updateOrderSpy,
    getMemberSpy,
    queryActiveMembersSpy,
  };
}

export function silenceLogger(): void {
  vi.spyOn(logger, 'info').mockImplementation(() => undefined);
  vi.spyOn(logger, 'warn').mockImplementation(() => undefined);
  vi.spyOn(logger, 'error').mockImplementation(() => undefined);
}

export interface MockMessagingHandle {
  messaging: Messaging;
  sendSpy: ReturnType<typeof vi.fn>;
}

export function createMockMessaging(): MockMessagingHandle {
  const sendSpy = vi.fn(async () => 'projects/test-project/messages/mock-id');
  const messaging = {
    send: sendSpy,
  } as unknown as Messaging;
  return { messaging, sendSpy };
}

export function makeTimestamp(input: string | Date): TimestampLike {
  const date = typeof input === 'string' ? new Date(input) : input;
  return {
    toDate: () => date,
  };
}

export function makeMember(
  overrides: Partial<FamilyMemberDocument> = {},
): FamilyMemberDocument {
  return {
    uid: 'uid-bo',
    displayName: 'Bố',
    phone: '0905111222',
    fcmToken: 'fcm-token-bo',
    isActive: true,
    ...overrides,
  };
}

export function makeOrder(overrides: Partial<OrderDocument> = {}): OrderDocument {
  return {
    id: 'order-001',
    createdBy: 'uid-tin',
    createdByName: 'Tín',
    updatedBy: 'uid-tin',
    assignedTo: null,
    assignedToName: null,
    status: 'PENDING',
    flowerType: 'WREATH',
    bannerText: 'Công ty XYZ kính viếng',
    addressText: '23 Trần Phú, Nha Trang',
    deliveryTimeMode: 'IN_15M',
    scheduledAt: makeTimestamp('2026-05-10T02:30:00.000Z'), // 09:30 Asia/Ho_Chi_Minh
    paymentStatus: 'UNPAID',
    codAmount: 800000,
    note: 'Gọi trước khi tới 5 phút',
    cancelReason: null,
    lastAlertMessage: null,
    ...overrides,
  };
}

export function createFcmError(
  code: string,
  nestedInErrorInfo = false,
): Error & { code?: string; errorInfo?: { code: string } } {
  const error = new Error(`FCM error: ${code}`) as Error & {
    code?: string;
    errorInfo?: { code: string };
  };
  if (nestedInErrorInfo) {
    error.errorInfo = { code };
  } else {
    error.code = code;
  }
  return error;
}
