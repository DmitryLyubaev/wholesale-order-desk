import { provideHttpClient } from '@angular/common/http';
import { bootstrapApplication } from '@angular/platform-browser';
import { OrderHistory } from './order-history';

bootstrapApplication(OrderHistory, { providers: [provideHttpClient()] })
  .catch((error: unknown) => console.error(error));
