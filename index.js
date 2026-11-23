/**
 * @format
 */

import { registerRootComponent } from 'expo';
import App from './App';

import { DashboardPreview } from './src/components/DashboardPreview';

registerRootComponent(
  process.env.EXPO_PUBLIC_DASHBOARD_PREVIEW === '1' ? DashboardPreview : App,
);
