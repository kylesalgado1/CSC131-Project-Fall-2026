import Constants from 'expo-constants';
import { StyleSheet } from 'react-native';
import { SafeAreaProvider, SafeAreaView } from 'react-native-safe-area-context';
import { WebView } from 'react-native-webview';

export function DashboardPreview() {
  const host = Constants.expoConfig?.hostUri?.split(':')[0] ?? 'localhost';
  const origin = `http://${host}:8082`;
  return (
    <SafeAreaProvider>
      <SafeAreaView style={styles.container}>
        <WebView
          source={{ uri: `${origin}/?live=1` }}
          originWhitelist={[origin]}
          onShouldStartLoadWithRequest={request =>
            request.url === 'about:blank' ||
            request.url.startsWith(`${origin}/`)
          }
        />
      </SafeAreaView>
    </SafeAreaProvider>
  );
}

const styles = StyleSheet.create({
  container: { flex: 1, backgroundColor: '#10151f' },
});
