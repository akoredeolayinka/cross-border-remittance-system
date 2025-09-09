# Cross-Border Remittance System

A blockchain-based system for secure, transparent, and low-cost cross-border remittances. This project provides an exchange-rate oracle and a pooled remittance mechanism to batch and settle transfers efficiently.

## Overview

- Reduce remittance fees and settlement time
- Provide transparent and auditable remittance flows
- Enable pooled settlements to save on fees

## Architecture

```
┌───────────────────────────────────────────────┐
│          Cross-Border Remittance System       │
├───────────────────────────────────────────────┤
│   ┌─────────────────────────┐  ┌────────────┐ │
│   │ Exchange Rate Oracle    │  │ Remittance │ │
│   │  • Rate updates         │  │   Pool     │ │
│   │  • Rate validation      │  │  • Deposit │ │
│   │  • Rate retrieval       │  │  • Batch   │ │
│   └─────────────────────────┘  │    settle  │ │
│                                └────────────┘ │
└───────────────────────────────────────────────┘
```

## Contracts

- `exchange-rate-oracle.clar`: Maintains exchange rates with timestamping
- `remittance-pool.clar`: Allows deposits and pooled settlement with per-user tracking

## Development

- Generate contracts:
```bash
clarinet contract new exchange-rate-oracle
clarinet contract new remittance-pool
```
- Check contracts:
```bash
clarinet check
```
- Test:
```bash
clarinet test
```

