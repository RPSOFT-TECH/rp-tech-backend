import '@testing-library/jest-dom/vitest';
import { cleanup } from '@testing-library/react';
import { afterEach, vi } from 'vitest';

Object.assign(globalThis, { IS_REACT_ACT_ENVIRONMENT: true });
vi.stubEnv('VITE_USAR_MOCKS', 'true');

afterEach(() => {
  cleanup();
});
