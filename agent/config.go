package main

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"math/big"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

const (
	appVersion  = "1.4.5"
	defaultPort = 8765
)

// Config is stored in C:\ProgramData\PCRemote\config.json
type Config struct {
	Port       int       `json:"port"`
	Token      string    `json:"token"`
	Name       string    `json:"name"`
	PairPIN    string    `json:"pairPin,omitempty"`
	PairExpiry time.Time `json:"pairExpiry,omitempty"`
	// Subnets allowed to talk to the agent (checked in addition to the Windows firewall rule).
	AllowedNets []string `json:"allowedNets"`
	// Secret ntfy.sh topic used to push alerts/reports to the phone (and wake intents back).
	NtfyTopic        string `json:"ntfyTopic"`
	NoPasswordOnWake bool   `json:"noPasswordOnWake,omitempty"`
	// DDNS name the app uses to reach home; the PC checks that it points to the real public IP.
	DDNS string `json:"ddns,omitempty"`
	// AllowInternet: also accept connections from outside the home network (router forwards the port).
	// Pairing still only works from the home network, and every request needs the token.
	AllowInternet bool `json:"allowInternet,omitempty"`
}

// firewallRemote is the "remoteip" of the Windows firewall rule.
func firewallRemote(c *Config) string {
	if c.AllowInternet {
		return "any"
	}
	return strings.Join(c.AllowedNets, ",")
}

var cfgMu sync.Mutex

func dataDir() string {
	pd := os.Getenv("ProgramData")
	if pd == "" {
		pd = `C:\ProgramData`
	}
	return filepath.Join(pd, "PCRemote")
}

func configPath() string { return filepath.Join(dataDir(), "config.json") }
func statePath() string  { return filepath.Join(dataDir(), "state.json") }
func logPath() string    { return filepath.Join(dataDir(), "agent.log") }

func randomHex(n int) string {
	b := make([]byte, n)
	if _, err := rand.Read(b); err != nil {
		panic(err)
	}
	return hex.EncodeToString(b)
}

func randomPIN() string {
	n, err := rand.Int(rand.Reader, big.NewInt(1000000))
	if err != nil {
		panic(err)
	}
	return fmt.Sprintf("%06d", n.Int64())
}

func loadConfig() (*Config, error) {
	cfgMu.Lock()
	defer cfgMu.Unlock()
	b, err := os.ReadFile(configPath())
	if err != nil {
		return nil, err
	}
	var c Config
	if err := json.Unmarshal(b, &c); err != nil {
		return nil, err
	}
	if c.Port == 0 {
		c.Port = defaultPort
	}
	if len(c.AllowedNets) == 0 {
		c.AllowedNets = defaultAllowedNets()
	}
	return &c, nil
}

func saveConfig(c *Config) error {
	cfgMu.Lock()
	defer cfgMu.Unlock()
	if err := os.MkdirAll(dataDir(), 0o755); err != nil {
		return err
	}
	b, _ := json.MarshalIndent(c, "", "  ")
	tmp := configPath() + ".tmp"
	if err := os.WriteFile(tmp, b, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, configPath())
}

func defaultAllowedNets() []string {
	// Any home / private network (whatever the router uses) + loopback.
	return []string{"192.168.0.0/16", "10.0.0.0/8", "172.16.0.0/12", "127.0.0.0/8"}
}

func ensureConfig() (*Config, error) {
	c, err := loadConfig()
	if err == nil && c.Token != "" {
		if c.NtfyTopic == "" {
			c.NtfyTopic = "stark-" + randomHex(16)
			return c, saveConfig(c)
		}
		return c, nil
	}
	host, _ := os.Hostname()
	c = &Config{
		Port:        defaultPort,
		Token:       randomHex(24),
		Name:        host,
		AllowedNets: defaultAllowedNets(),
		NtfyTopic:   "stark-" + randomHex(16),
	}
	return c, saveConfig(c)
}

func newPairPIN(c *Config, ttl time.Duration) (string, error) {
	c.PairPIN = randomPIN()
	c.PairExpiry = time.Now().Add(ttl)
	return c.PairPIN, saveConfig(c)
}
