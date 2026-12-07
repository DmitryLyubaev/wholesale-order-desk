import { expect, test } from '@playwright/test';

test('opens a saved order and clears it when the customer changes', async ({ page }) => {
  await page.goto('/history/');
  await expect(page.getByRole('heading', { name: 'Order history' })).toBeVisible();

  const customer = page.getByLabel('Customer', { exact: true });
  await customer.selectOption('C002');

  const orders = page.getByRole('region', { name: 'Saved orders' });
  const orderRows = orders.getByRole('listitem');
  await expect(orderRows).toHaveCount(2);
  await expect(orderRows.nth(0).getByRole('button', { name: /Order #2\b/ })).toBeVisible();
  await expect(orderRows.nth(0).getByText('Cancelled', { exact: true })).toBeVisible();
  await expect(orderRows.nth(0).getByText('$99.95', { exact: true })).toBeVisible();
  await expect(orderRows.nth(0).locator('time')).toHaveText('1 Dec 2026');
  await expect(orderRows.nth(1).getByText('Dispatched', { exact: true })).toBeVisible();
  await expect(orderRows.nth(1).getByText('$210.00', { exact: true })).toBeVisible();
  await Promise.all([
    page.waitForResponse((response) =>
      new URL(response.url()).pathname === '/api/orders/1' &&
      response.request().method() === 'GET' && response.ok()),
    orderRows.nth(1).getByRole('button', { name: /Order #1\b/ }).click(),
  ]);
  const details = page.getByRole('region', { name: 'Order details' });
  await expect(details.getByRole('heading', { name: 'Order #1', exact: true })).toBeVisible();
  await expect(details.getByText('Dispatched', { exact: true })).toBeVisible();
  await expect(details.locator('time')).toHaveText(['1 Dec 2026', '1 Dec 2026']);
  await expect(details.getByRole('cell', { name: 'Crushed tomatoes, carton of 12', exact: true })).toBeVisible();
  await expect(details.getByRole('cell', { name: 'P001', exact: true })).toBeVisible();
  await expect(details.getByRole('cell', { name: '20', exact: true })).toBeVisible();
  await expect(details.getByText('Saved total', { exact: true })).toBeVisible();
  await expect(details.getByText('$210.00', { exact: true })).toBeVisible();

  if (process.env.WOD_HISTORY_SCREENSHOT) {
    await page.screenshot({ path: process.env.WOD_HISTORY_SCREENSHOT, fullPage: true });
  }

  let resumeOrders!: () => void;
  const customerOrdersMayLoad = new Promise<void>((resolve) => { resumeOrders = resolve; });
  await page.route('**/api/customers/C003/orders', async (route) => {
    await customerOrdersMayLoad;
    await route.continue();
  });

  try {
    await customer.selectOption('C003');
    await expect(orders.getByText('Loading saved orders…', { exact: true })).toBeVisible();
    await expect(orders.getByRole('listitem')).toHaveCount(0);
    await expect(details.getByRole('heading', { name: 'Order #1', exact: true })).toHaveCount(0);
    await expect(details.getByText('Crushed tomatoes, carton of 12', { exact: true })).toHaveCount(0);
    await expect(details.getByText('$210.00', { exact: true })).toHaveCount(0);
  } finally {
    resumeOrders();
  }

  await expect(orders.getByText('No saved orders', { exact: true })).toBeVisible();
  await expect(orders.getByRole('listitem')).toHaveCount(0);
  await expect(details.getByRole('heading', { name: 'Order #1', exact: true })).toHaveCount(0);
});
