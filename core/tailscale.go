package core

import (
	"context"
	"errors"
	"reflect"
	"sort"
	"time"

	"github.com/metacubex/mihomo/adapter"
	"github.com/metacubex/mihomo/adapter/outbound"
	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/tunnel"
)

// A tailscale outbound is a tsnet node owned by the Core: the host can ask it
// for its backend state, hand the user a login URL, or drop the registration.
// Nothing here reaches the dial path, so an outbound that never logs in still
// fails its dials with the state the card shows.
const (
	tailscaleLoginTimeout  = 30 * time.Second
	tailscaleLogoutTimeout = 15 * time.Second
	tailscaleStatusTimeout = 15 * time.Second
)

type TailscaleParams struct {
	ProxyName string `json:"proxy-name"`
}

type TailscaleProxyStatus struct {
	Name         string   `json:"name"`
	BackendState string   `json:"backend-state"`
	AuthURL      string   `json:"auth-url,omitempty"`
	TailscaleIPs []string `json:"tailscale-ips,omitempty"`
	Hostname     string   `json:"hostname"`
	DNSName      string   `json:"dns-name,omitempty"`
	SelfOnline   bool     `json:"self-online"`
	Running      bool     `json:"running"`
	Started      bool     `json:"started"`
	ControlURL   string   `json:"control-url,omitempty"`
	Health       []string `json:"health,omitempty"`
	LastError    string   `json:"last-error,omitempty"`
}

type TailscaleStatuses struct {
	Proxies []TailscaleProxyStatus `json:"proxies"`
}

func toTailscaleProxyStatus(name string, status outbound.TailscaleStatus) TailscaleProxyStatus {
	return TailscaleProxyStatus{
		Name:         name,
		BackendState: status.BackendState,
		AuthURL:      status.AuthURL,
		TailscaleIPs: status.TailscaleIPs,
		Hostname:     status.Hostname,
		DNSName:      status.DNSName,
		SelfOnline:   status.SelfOnline,
		Running:      status.Running,
		Started:      status.Started,
		ControlURL:   status.ControlURL,
		Health:       status.Health,
		LastError:    status.LastError,
	}
}

// tailscaleOutbounds unwraps adapter.Proxy to the tailscale adapter itself; the
// tunnel holds every outbound wrapped, the built-ins included. AllProxies is the
// live registry: Proxies is the legacy map that a config applied from a setup
// call never fills.
func tailscaleOutbounds() map[string]*outbound.Tailscale {
	outbounds := make(map[string]*outbound.Tailscale)
	for name, proxy := range tunnel.AllProxies() {
		if tailscale := tailscaleOf(proxy); tailscale != nil {
			outbounds[name] = tailscale
		}
	}
	return outbounds
}

// tailscaleOf digs the adapter out of what the tunnel holds. mihomo wraps a
// parsed adapter in an unexported autoCloseProxyAdapter whose exported
// embedded field, named after its interface, is the one that answers here.
func tailscaleOf(proxy constant.Proxy) *outbound.Tailscale {
	adapterProxy, ok := proxy.(*adapter.Proxy)
	if !ok {
		return nil
	}
	if tailscale, ok := adapterProxy.ProxyAdapter.(*outbound.Tailscale); ok {
		return tailscale
	}
	value := reflect.ValueOf(adapterProxy.ProxyAdapter)
	if value.Kind() != reflect.Pointer || value.IsNil() {
		return nil
	}
	field := value.Elem().FieldByName("ProxyAdapter")
	if !field.IsValid() || !field.CanInterface() {
		return nil
	}
	tailscale, _ := field.Interface().(*outbound.Tailscale)
	return tailscale
}

func requireTailscaleOutbound(name string) (*outbound.Tailscale, error) {
	if name == "" {
		return nil, errors.New("tailscale: a proxy name is required")
	}
	tailscale, ok := tailscaleOutbounds()[name]
	if !ok {
		return nil, errors.New("tailscale: no tailscale outbound named " + name + " in the running config")
	}
	return tailscale, nil
}

// handleTailscaleStatus answers one named outbound, or every tailscale
// outbound the config carries when the name is left out, so the page can offer
// one a subscription brought with it as well as the app's own.
func handleTailscaleStatus(params *TailscaleParams) (*TailscaleStatuses, error) {
	ctx, cancel := context.WithTimeout(context.Background(), tailscaleStatusTimeout)
	defer cancel()
	outbounds := tailscaleOutbounds()
	if params.ProxyName != "" {
		tailscale, ok := outbounds[params.ProxyName]
		if !ok {
			return nil, errors.New("tailscale: no tailscale outbound named " + params.ProxyName + " in the running config")
		}
		return &TailscaleStatuses{
			Proxies: []TailscaleProxyStatus{
				toTailscaleProxyStatus(params.ProxyName, tailscale.GetStatus(ctx)),
			},
		}, nil
	}
	names := make([]string, 0, len(outbounds))
	for name := range outbounds {
		names = append(names, name)
	}
	sort.Strings(names)
	statuses := &TailscaleStatuses{Proxies: make([]TailscaleProxyStatus, 0, len(names))}
	for _, name := range names {
		statuses.Proxies = append(statuses.Proxies, toTailscaleProxyStatus(name, outbounds[name].GetStatus(ctx)))
	}
	return statuses, nil
}

// handleTailscaleLogin starts the node if it has never dialled and answers the
// control URL for the browser to open; a node that already holds a
// registration answers Running instead.
func handleTailscaleLogin(params *TailscaleParams) (*TailscaleStatuses, error) {
	tailscale, err := requireTailscaleOutbound(params.ProxyName)
	if err != nil {
		return nil, err
	}
	ctx, cancel := context.WithTimeout(context.Background(), tailscaleLoginTimeout)
	defer cancel()
	status, err := tailscale.StartInteractiveLogin(ctx)
	if err != nil {
		return nil, err
	}
	return &TailscaleStatuses{
		Proxies: []TailscaleProxyStatus{toTailscaleProxyStatus(params.ProxyName, status)},
	}, nil
}

func handleTailscaleLogout(params *TailscaleParams) (*TailscaleStatuses, error) {
	tailscale, err := requireTailscaleOutbound(params.ProxyName)
	if err != nil {
		return nil, err
	}
	ctx, cancel := context.WithTimeout(context.Background(), tailscaleLogoutTimeout)
	defer cancel()
	if err := tailscale.Logout(ctx); err != nil {
		return nil, err
	}
	return &TailscaleStatuses{
		Proxies: []TailscaleProxyStatus{
			toTailscaleProxyStatus(params.ProxyName, tailscale.GetStatus(ctx)),
		},
	}, nil
}
