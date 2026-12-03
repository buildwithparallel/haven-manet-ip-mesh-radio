package main

import "testing"

func TestHeardNeighborShowsWithoutItsAgent(t *testing.T) {
	sig := -72.0
	local := &nodeReading{
		host: "purple", ip: "10.41.0.6", role: "point", mac: "aa:aa",
		peers: []peerReading{{mac: "0c:bf:74:1a:c9:3a", signal: &sig, plink: "ESTAB"}},
	}
	v := &view{
		nodes: []*nodeReading{local},
		byMAC: map[string]*nodeReading{"aa:aa": local},
		alias: map[string]string{},
	}
	nodes := assembleMesh(v, "10.41.0.6")
	if len(nodes) != 2 {
		t.Fatalf("got %d nodes, want purple plus the radio it hears", len(nodes))
	}
	if nodes[0].N != "purple" || len(nodes[0].Links) != 1 || nodes[0].Links[0].S == nil || *nodes[0].Links[0].S != sig {
		t.Fatalf("purple card = %+v", nodes[0])
	}
	if nodes[1].Role != "heard" || nodes[1].N != "0c:bf:74:1a:c9:3a" {
		t.Fatalf("heard card = %+v", nodes[1])
	}
	if nodes[1].Links[0].N != "purple" || *nodes[1].Links[0].S != sig {
		t.Fatalf("heard signal = %+v", nodes[1].Links)
	}
}

func TestNamedNeighborIsNotDuplicated(t *testing.T) {
	sig := -60.0
	txp := 21.0
	kite := &nodeReading{host: "kite", ip: "10.41.0.7", role: "point", mac: "0c:bf:74:1a:c9:3a", txp: &txp}
	local := &nodeReading{
		host: "purple", ip: "10.41.0.6", role: "point", mac: "aa:aa",
		peers: []peerReading{{mac: kite.mac, signal: &sig, plink: "ESTAB"}},
	}
	v := &view{
		nodes: []*nodeReading{local, kite},
		byMAC: map[string]*nodeReading{local.mac: local, kite.mac: kite},
		alias: map[string]string{},
	}
	nodes := assembleMesh(v, "10.41.0.6")
	if len(nodes) != 2 {
		t.Fatalf("got %d nodes, a reached agent should not be listed twice", len(nodes))
	}
	heard := heardFrom(v, local)
	if len(heard) != 1 || heard[0].Txp == nil || *heard[0].Txp != txp {
		t.Fatalf("heard TX power = %+v", heard)
	}
}
