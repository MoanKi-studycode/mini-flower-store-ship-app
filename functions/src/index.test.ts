import { beforeEach, describe, expect, it, vi } from 'vitest';
import {
  FUNCTION_MEMORY,
  FUNCTION_TIMEOUT_SECONDS,
  FUNCTIONS_REGION,
  MAX_INSTANCES,
  MIN_INSTANCES,
  ORDERS_COLLECTION,
} from './constants';
import type { OrderDocument } from './types';

interface RegisteredTrigger {
  documentPath: string;
  handler: (event: unknown) => Promise<void>;
}

const createdTriggers: RegisteredTrigger[] = [];
const updatedTriggers: RegisteredTrigger[] = [];

const setGlobalOptionsMock = vi.fn();
const getAppsMock = vi.fn(() => []);
const initializeAppMock = vi.fn();
const handleNewOrderMock = vi.fn();
const handleOrderChangedMock = vi.fn();

vi.mock('firebase-admin/app', () => ({
  getApps: getAppsMock,
  initializeApp: initializeAppMock,
}));

vi.mock('firebase-functions/v2', () => ({
  setGlobalOptions: setGlobalOptionsMock,
}));

vi.mock('firebase-functions/v2/firestore', () => ({
  onDocumentCreated: vi.fn(
    (documentPath: string, handler: (event: unknown) => Promise<void>) => {
      const entry = { documentPath, handler };
      createdTriggers.push(entry);
      return entry;
    },
  ),
  onDocumentUpdated: vi.fn(
    (documentPath: string, handler: (event: unknown) => Promise<void>) => {
      const entry = { documentPath, handler };
      updatedTriggers.push(entry);
      return entry;
    },
  ),
}));

vi.mock('./notify_new_order', () => ({
  handleNewOrder: handleNewOrderMock,
}));

vi.mock('./notify_order_changed', () => ({
  handleOrderChangedWhileDelivering: handleOrderChangedMock,
}));

describe('index.ts Cloud Functions v2 wiring', () => {
  beforeEach(async () => {
    createdTriggers.length = 0;
    updatedTriggers.length = 0;
    setGlobalOptionsMock.mockClear();
    getAppsMock.mockClear();
    initializeAppMock.mockClear();
    handleNewOrderMock.mockReset();
    handleOrderChangedMock.mockReset();
    vi.resetModules();
  });

  it('configures region/maxInstances, initializes Firebase Admin once, and wires both Firestore triggers', async () => {
    await import('./index');

    expect(setGlobalOptionsMock).toHaveBeenCalledWith({
      region: FUNCTIONS_REGION,
      minInstances: MIN_INSTANCES,
      maxInstances: MAX_INSTANCES,
      memory: FUNCTION_MEMORY,
      timeoutSeconds: FUNCTION_TIMEOUT_SECONDS,
    });
    expect(initializeAppMock).toHaveBeenCalledTimes(1);

    expect(createdTriggers).toHaveLength(1);
    expect(createdTriggers[0]?.documentPath).toBe(
      `${ORDERS_COLLECTION}/{orderId}`,
    );

    expect(updatedTriggers).toHaveLength(1);
    expect(updatedTriggers[0]?.documentPath).toBe(
      `${ORDERS_COLLECTION}/{orderId}`,
    );

    const newOrderData: OrderDocument = {
      status: 'PENDING',
      addressText: '23 Trần Phú',
    };
    await createdTriggers[0]?.handler({
      params: { orderId: 'order-created-1' },
      data: { data: () => newOrderData },
    });
    expect(handleNewOrderMock).toHaveBeenCalledWith(
      'order-created-1',
      newOrderData,
    );

    const beforeData: OrderDocument = {
      status: 'DELIVERING',
      bannerText: 'Cũ',
    };
    const afterData: OrderDocument = {
      status: 'DELIVERING',
      bannerText: 'Mới',
    };
    await updatedTriggers[0]?.handler({
      params: { orderId: 'order-updated-1' },
      data: {
        before: { data: () => beforeData },
        after: { data: () => afterData },
      },
    });
    expect(handleOrderChangedMock).toHaveBeenCalledWith(
      'order-updated-1',
      beforeData,
      afterData,
    );
  });

  it('forwards undefined snapshots safely when event.data is missing and skips initializeApp if already initialized', async () => {
    getAppsMock.mockReturnValueOnce([{} as never]);

    await import('./index');

    expect(initializeAppMock).not.toHaveBeenCalled();

    await createdTriggers[0]?.handler({
      params: { orderId: 'order-no-data' },
      data: undefined,
    });
    expect(handleNewOrderMock).toHaveBeenCalledWith('order-no-data', undefined);

    await updatedTriggers[0]?.handler({
      params: { orderId: 'order-no-diff' },
      data: undefined,
    });
    expect(handleOrderChangedMock).toHaveBeenCalledWith(
      'order-no-diff',
      undefined,
      undefined,
    );
  });
});
