#!/usr/bin/env python3
"""Checks the app's token list against the chains. Run it after editing the list.

    python3 -I tools/check-token-list.py

The list is kept by hand, in Packages/EthmetalKit/Sources/EthmetalKit/Resources/token-list.json. A token
belongs on it when all of it on that chain is worth enough (WORTH below), or when it's the same asset as
one that does and $1 million of it is there.

- Its `decimals` must be what the contract says: a wrong number makes values wrong by powers of ten.
- It must answer `balanceOf`, or the app would report it as unreadable forever.
- What's worth too little by now, or has no price, is printed as a hint. That isn't a failure.

Needs only Python's standard library, the default RPC servers and DefiLlama.
"""

import json
import sys
import urllib.request
from pathlib import Path

LIST = Path(__file__).parent.parent / "Packages/EthmetalKit/Sources/EthmetalKit/Resources/token-list.json"
# The server, DefiLlama's name for the chain, and what a token has to be worth there, in dollars.
CHAINS = {
    1: ("https://rpc.zxstim.com/rpc/ethereum", "ethereum"),
    42161: ("https://rpc.zxstim.com/rpc/arbitrum", "arbitrum"),
    8453: ("https://rpc.zxstim.com/rpc/base", "base"),
}
WORTH = {1: 100_000_000, 42161: 10_000_000, 8453: 10_000_000}
WORTH_ELSEWHERE = 1_000_000
MULTICALL3 = "0xca11bde05977b3631167028862be2a173976ca11"
DECIMALS, TOTAL_SUPPLY = "313ce567", "18160ddd"
# balanceOf(0x…dEaD): any address does.
BALANCE_OF = "70a08231" + "dead".rjust(64, "0")


def word(number):
    return format(number, "064x")


def aggregate3(calls):
    """Call data for Multicall3's aggregate3, where a call may fail."""
    offsets, bodies = [], []
    position = 32 * len(calls)
    for target, data in calls:
        padded = data + "0" * (-len(data) % 64)
        body = target[2:].rjust(64, "0") + word(1) + word(96) + word(len(data) // 2) + padded
        offsets.append(word(position))
        bodies.append(body)
        position += len(body) // 2
    return "0x82ad56cb" + word(32) + word(len(calls)) + "".join(offsets) + "".join(bodies)


def results(data, count):
    """Each call's answer as a number, or None for one that failed."""
    data = data[2:]
    at = lambda byte: int(data[byte * 2 : byte * 2 + 64], 16)
    start = at(0) + 32
    assert at(at(0)) == count
    values = []
    for index in range(count):
        item = start + at(start + 32 * index)
        values.append(at(item + 96) if at(item) and at(item + 64) >= 32 else None)
    return values


def fetch(url, body=None):
    headers = {"Content-Type": "application/json", "User-Agent": "token-list-checker"}
    with urllib.request.urlopen(urllib.request.Request(url, body, headers), timeout=60) as response:
        return json.load(response)


def call(url, calls):
    params = [{"to": MULTICALL3, "data": aggregate3(calls)}, "latest"]
    body = {"jsonrpc": "2.0", "id": 1, "method": "eth_call", "params": params}
    return results(fetch(url, json.dumps(body).encode())["result"], len(calls))


def main():
    tokens = json.loads(LIST.read_text())["tokens"]
    wrong, hints, worth = [], [], {}
    for chain, (url, slug) in CHAINS.items():
        own = [token for token in tokens if token["chain"] == chain]
        for start in range(0, len(own), 80):
            batch = own[start : start + 80]
            answers = call(url, [(t["address"], data) for t in batch for data in (DECIMALS, BALANCE_OF, TOTAL_SUPPLY)])
            coins = fetch("https://coins.llama.fi/prices/current/" + ",".join(f"{slug}:{t['address']}" for t in batch))["coins"]
            for index, token in enumerate(batch):
                decimals, balance, supply = answers[index * 3 : index * 3 + 3]
                label = f"{token['symbol']} on {slug} ({token['address']})"
                if decimals is None or balance is None:
                    wrong.append(f"{label}: its contract doesn't answer")
                elif decimals != token["decimals"]:
                    wrong.append(f"{label}: decimals are {decimals}, not {token['decimals']}")
                coin = coins.get(f"{slug}:{token['address']}")
                if coin and supply is not None:
                    worth[chain, token["address"]] = coin["price"] * supply / 10 ** token["decimals"]
                else:
                    hints.append(f"{label}: no price")

    def is_big(token):
        return worth.get((token["chain"], token["address"]), 0) >= WORTH[token["chain"]]

    big = {token["group"] for token in tokens if "group" in token and is_big(token)}
    for token in tokens:
        value = worth.get((token["chain"], token["address"]))
        if value is not None and not is_big(token) and not (token.get("group") in big and value >= WORTH_ELSEWHERE):
            hints.append(f"{token['symbol']} on {CHAINS[token['chain']][1]}: worth ${value:,.0f} by now")

    for line in hints:
        print("hint:", line)
    for line in wrong:
        print("WRONG:", line)
    print(f"{len(tokens)} tokens, {len(wrong)} wrong")
    sys.exit(1 if wrong else 0)


main()
