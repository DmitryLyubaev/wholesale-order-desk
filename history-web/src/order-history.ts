import { DatePipe } from '@angular/common';
import { HttpClient } from '@angular/common/http';
import { Component, inject, signal } from '@angular/core';
import { toSignal } from '@angular/core/rxjs-interop';
import { Observable, Subject, catchError, map, of, startWith, switchMap } from 'rxjs';

interface Customer {
  id: string;
  name: string;
}

interface Product {
  id: string;
  name: string;
}

interface OrderLine {
  productId: string;
  quantity: number;
}

interface SavedOrder {
  orderId: number;
  cancelled: boolean;
  dispatchDate: string | null;
  orderTotalCents: number;
  lines: OrderLine[];
}

interface SavedOrderSummary extends SavedOrder {
  orderDate: string | null;
}

interface SavedOrderDetails extends SavedOrder {
  customerId: string;
}

type LoadState<T> =
  | { kind: 'idle' }
  | { kind: 'loading' }
  | { kind: 'ready'; data: T }
  | { kind: 'error' };

const idle = { kind: 'idle' } as const;

function load<T>(request: Observable<T>): Observable<LoadState<T>> {
  return request.pipe(
    map((data): LoadState<T> => ({ kind: 'ready', data })),
    catchError(() => of({ kind: 'error' } as const)),
    startWith({ kind: 'loading' } as const),
  );
}

@Component({
  selector: 'app-order-history',
  imports: [DatePipe],
  templateUrl: './order-history.html',
})
export class OrderHistory {
  private readonly http = inject(HttpClient);
  private readonly customerSelection = new Subject<string>();
  private readonly orderSelection = new Subject<SavedOrderSummary | null>();

  protected readonly customers = toSignal(load(this.http.get<Customer[]>('/api/customers')), {
    requireSync: true,
  });

  protected readonly products = toSignal(this.http.get<Product[]>('/api/products').pipe(
    map((products) => new Map(products.map((product) => [product.id, product.name]))),
    catchError(() => of(new Map<string, string>())),
  ), { initialValue: new Map<string, string>() });

  protected readonly orders = toSignal(this.customerSelection.pipe(
    switchMap((customerId) => customerId
      ? load(this.http.get<SavedOrderSummary[]>(`/api/customers/${encodeURIComponent(customerId)}/orders`))
      : of(idle)),
  ), { initialValue: idle });

  protected readonly details = toSignal(this.orderSelection.pipe(
    switchMap((order) => order
      ? load(this.http.get<SavedOrderDetails>(`/api/orders/${order.orderId}`).pipe(
        map((details) => ({ ...details, orderDate: order.orderDate })),
      ))
      : of(idle)),
  ), { initialValue: idle });

  protected readonly activeOrderId = signal<number | null>(null);

  protected selectCustomer(customerId: string): void {
    this.activeOrderId.set(null);
    this.orderSelection.next(null);
    this.customerSelection.next(customerId);
  }

  protected selectOrder(order: SavedOrderSummary): void {
    this.activeOrderId.set(order.orderId);
    this.orderSelection.next(order);
  }

  protected status(order: SavedOrder): 'Open' | 'Cancelled' | 'Dispatched' {
    if (order.cancelled) return 'Cancelled';
    return order.dispatchDate === null ? 'Open' : 'Dispatched';
  }

  protected money(cents: number): string {
    const absoluteCents = Math.abs(cents);
    const dollars = Math.floor(absoluteCents / 100).toLocaleString('en-US');
    const remainder = String(absoluteCents % 100).padStart(2, '0');
    return `${cents < 0 ? '-' : ''}$${dollars}.${remainder}`;
  }
}
