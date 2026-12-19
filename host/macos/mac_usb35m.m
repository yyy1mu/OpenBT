#import <Foundation/Foundation.h>
#import <IOBluetooth/IOBluetooth.h>
#include <signal.h>
#include <termios.h>
#include <unistd.h>

__attribute__((used,section("__TEXT,__info_plist")))
static const char info[] =
"<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
"<plist version=\"1.0\"><dict>"
"<key>CFBundleIdentifier</key><string>org.omnicorelab.USB35M</string>"
"<key>CFBundleName</key><string>OmniCore USB35M</string>"
"<key>CFBundleVersion</key><string>1</string>"
"<key>NSBluetoothAlwaysUsageDescription</key>"
"<string>Pair with the OmniCore test board and check encrypted Classic L2CAP echo. No keyboard input.</string>"
"</dict></plist>";

static NSData *probe(unsigned serial, NSData *nonce, BOOL receipt);
static BOOL matches(NSData *expected, const void *data, size_t length);
static int check(void) {
    NSData *nonce = [NSData dataWithBytes:"abcdefghijkl" length:12];
    NSData *first = probe(0, nonce, NO), *last = probe(5, nonce, YES);
    if (!matches(first, "M35?\000abcdefghijkl", 17) || !matches(last, "M35!\005abcdefghijkl", 17) ||
        matches(first, "M35?\001abcdefghijkl", 17) || matches(first, "M35?", 4) ||
        matches(first, "M35?\000abcdefghijkx", 17) || matches(nil, NULL, 0)) return 1;
    puts("USB35M wire self-test passed");
    return 0;
}

static NSData *probe(unsigned serial, NSData *nonce, BOOL receipt) {
    if (nonce.length != 12 || serial > 5) return nil;
    uint8_t header[] = {'M','3','5',receipt ? '!' : '?',serial};
    NSMutableData *data = [NSMutableData dataWithBytes:header length:sizeof header];
    [data appendData:nonce];
    return data;
}

static BOOL matches(NSData *expected, const void *data, size_t length) {
    return data && length == 17 && expected.length == length && !memcmp(expected.bytes, data, length);
}

static volatile sig_atomic_t interrupted;
static void stop(int sig) { (void)sig; interrupted = 1; }
static double now(void) { return NSProcessInfo.processInfo.systemUptime; }
static NSString *canonical(NSString *address) {
    return [address.uppercaseString stringByReplacingOccurrencesOfString:@"-" withString:@":"];
}

@interface Trial : NSObject <IOBluetoothDevicePairDelegate, IOBluetoothL2CAPChannelDelegate>
@property(strong) IOBluetoothDevice *board;
@property(strong) IOBluetoothDevicePair *pair;
@property(strong) IOBluetoothL2CAPChannel *echo, *control, *interrupt;
@property(strong) NSData *outgoing, *nonce;
@property BOOL enroll, hid, confirmed, connected, opening, ready, writing, waiting, receipt, done, passed;
@property unsigned count;
@property double deadline, next;
- (void)tick;
@end

@implementation Trial
- (void)fail:(const char *)stage status:(IOReturn)status {
    if (!self.done) fprintf(stderr, "USB35M %s status=0x%08x echoes=%u\n", stage, status, self.count);
    self.done = YES;
}
- (BOOL)secure {
    return self.board.isConnected && self.board.isPaired && self.board.getEncryptionMode != kEncryptionDisabled;
}
- (void)devicePairingPINCodeRequest:(id)sender {
    [self fail:"unexpected PIN" status:kIOReturnUnsupported];
}
- (void)devicePairingUserPasskeyNotification:(id)sender passkey:(BluetoothPasskey)passkey {
    [self fail:"unexpected passkey" status:kIOReturnUnsupported];
}
- (void)devicePairingUserConfirmationRequest:(id)sender numericValue:(BluetoothNumericValue)value {
    if (sender != self.pair || self.done || self.confirmed || value > 999999 || !isatty(STDIN_FILENO) || !isatty(STDOUT_FILENO)) {
        [self fail:"comparison unavailable" status:kIOReturnNotPermitted]; return;
    }
    if (tcflush(STDIN_FILENO, TCIFLUSH)) { [self fail:"terminal" status:kIOReturnError]; return; }
    printf("Compare with OmniCore: %06u. Type yes only if identical: ", (unsigned)value); fflush(stdout);
    char line[16];
    fd_set fds; FD_ZERO(&fds); FD_SET(STDIN_FILENO, &fds);
    struct timeval timeout = {(long)MAX(0, self.deadline-now()), 0};
    self.confirmed = select(1,&fds,NULL,NULL,&timeout)==1 && fgets(line,sizeof line,stdin) &&
        !strcasecmp(line,"yes\n") && now() < self.deadline && !interrupted;
    [self.pair replyUserConfirmation:self.confirmed];
    if (!self.confirmed) [self fail:"comparison denied" status:kIOReturnAborted];
}
- (void)devicePairingFinished:(id)sender error:(IOReturn)error {
    if (sender != self.pair || error || !self.confirmed) { [self fail:"pair" status:error]; return; }
    self.connected = YES;
}
- (void)connectionComplete:(IOBluetoothDevice *)device status:(IOReturn)status {
    if (device != self.board || status) { [self fail:"connect" status:status]; return; }
    self.connected = YES;
}
- (void)open:(BluetoothL2CAPPSM)psm {
    self.opening = YES;
    IOBluetoothL2CAPChannel *channel = nil;
    IOReturn rc = [self.board openL2CAPChannelAsync:&channel withPSM:psm delegate:self];
    if (rc || !channel) { [self fail:"open channel" status:rc]; return; }
    if (psm == 0x1001) self.echo = channel;
    else if (psm == 17) self.control = channel;
    else self.interrupt = channel;
}
- (void)l2capChannelOpenComplete:(IOBluetoothL2CAPChannel *)channel status:(IOReturn)status {
    if (self.done) return;
    if (status || channel.device != self.board || !self.opening ||
        (channel != self.echo && channel != self.control && channel != self.interrupt)) {
        [self fail:"channel completion" status:status]; return;
    }
    self.opening = NO;
    printf("L2CAP open psm=%u\n",channel.PSM);
    if (channel == self.echo) self.ready = YES;
    if (channel == self.control) [self open:19];
}
- (void)l2capChannelClosed:(IOBluetoothL2CAPChannel *)channel {
    if (!self.done) [self fail:"early close" status:kIOReturnNotOpen];
}
- (void)l2capChannelWriteComplete:(IOBluetoothL2CAPChannel *)channel refcon:(void *)ref status:(IOReturn)status {
    if (self.done) return;
    if (status || channel != self.echo || !self.writing) { [self fail:"write callback" status:status]; return; }
    self.writing = NO;
    if (self.receipt) { self.passed = YES; self.done = YES; }
}
- (void)l2capChannelData:(IOBluetoothL2CAPChannel *)channel data:(void *)data length:(size_t)length {
    if (self.done) return;
    if (channel != self.echo || !self.waiting || !self.secure || !matches(self.outgoing,data,length)) {
        [self fail:"unexpected data" status:kIOReturnError]; return;
    }
    self.waiting = NO;
    self.count++;
    printf("Matched echo %u encrypted=1\n",self.count);
    if (self.hid && self.count == 1) [self open:17];
}
- (void)tick {
    if (self.done || !self.connected || self.opening) return;
    if (!self.board.isConnected) { [self fail:"disconnected" status:kIOReturnNotOpen]; return; }
    if (!self.echo) { [self open:0x1001]; return; }
    if (!self.ready || self.writing || self.waiting || !self.secure) return;
    self.receipt = self.count == (self.enroll ? 1 : 6);
    if (!self.receipt) {
        if (now() < self.next) return;
        uint8_t nonce[12]; arc4random_buf(nonce,sizeof nonce);
        self.nonce = [NSData dataWithBytes:nonce length:sizeof nonce];
        self.next = now()+1.05;
    }
    self.outgoing = probe(self.count-self.receipt,self.nonce,self.receipt);
    self.waiting = !self.receipt;
    self.writing = YES;
    IOReturn rc = [self.echo writeAsync:(void *)self.outgoing.bytes length:(UInt16)self.outgoing.length refcon:NULL];
    if (rc) [self fail:"write" status:rc];
}
@end

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc == 2 && !strcmp(argv[1],"--self-test")) return check();
        if (argc != 2 || (strcmp(argv[1],"enroll") && strcmp(argv[1],"reconnect") && strcmp(argv[1],"hid"))) {
            fprintf(stderr,"Usage: mac_usb35m --self-test|enroll|reconnect|hid\n"); return 2;
        }
        if (!isatty(STDIN_FILENO) || !isatty(STDOUT_FILENO)) return 2;
        signal(SIGINT,stop); signal(SIGTERM,stop); setbuf(stdout,NULL);
        Trial *t = [Trial new];
        t.enroll = !strcmp(argv[1],"enroll"); t.hid = !strcmp(argv[1],"hid");
        NSString *address = @"02:82:00:C0:DE:42";
        if (![canonical(IOBluetoothHostController.defaultController.addressAsString) isEqual:@"02:00:00:00:00:22"]) {
            fprintf(stderr,"Wrong controller or Bluetooth permission missing\n"); return 2;
        }
        t.board = [IOBluetoothDevice deviceWithAddressString:address];
        if (![canonical(t.board.addressString) isEqual:address] || t.board.isConnected || t.board.isPaired == t.enroll) {
            fprintf(stderr,"Check target, existing connection or binding mode\n"); return 2;
        }
        printf("Wait for MAC_PAGE_READY on omnicore-lab, then press Return: ");
        if (getchar() != '\n' || interrupted || t.board.isConnected || t.board.isPaired == t.enroll) return 2;
        t.deadline = now()+11;
        IOReturn rc;
        if (t.enroll) {
            t.pair = [IOBluetoothDevicePair pairWithDevice:t.board];
            if (!t.pair) return 2;
            t.pair.delegate = t;
            rc = [t.pair start];
        } else rc = [t.board openConnection:t withPageTimeout:0x2000 authenticationRequired:YES];
        if (rc) { [t fail:"page" status:rc]; return 1; }
        while (!t.done && !interrupted && now()<t.deadline) {
            @autoreleasepool {
                [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
                [t tick];
            }
        }
        if (!t.done) [t fail:"interrupted or timeout" status:kIOReturnTimeout];
        t.pair.delegate = nil;
        if (!t.passed) [t.pair stop];
        if (t.passed) {
            puts("Mac echo matched; verify board receipt and TX stop on omnicore-lab");
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.35]];
        }
        [t.interrupt closeChannel]; [t.control closeChannel]; [t.echo closeChannel];
        if (t.board.isConnected) [t.board closeConnection];
        return t.passed ? 0 : 1;
    }
}
