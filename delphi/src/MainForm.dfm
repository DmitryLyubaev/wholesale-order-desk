object frmMain: TfrmMain
  Left = 0
  Top = 0
  Caption = 'Credit check'
  ClientHeight = 658
  ClientWidth = 640
  Color = clBtnFace
  Font.Charset = DEFAULT_CHARSET
  Font.Color = clWindowText
  Font.Height = -12
  Font.Name = 'Segoe UI'
  Font.Style = []
  OldCreateOrder = False
  Position = poScreenCenter
  OnCreate = FormCreate
  OnDestroy = FormDestroy
  PixelsPerInch = 96
  TextHeight = 15
  object lblCustomer: TLabel
    Left = 16
    Top = 19
    Width = 52
    Height = 15
    Caption = 'Customer'
  end
  object lblProduct: TLabel
    Left = 16
    Top = 137
    Width = 44
    Height = 15
    Caption = 'Product'
  end
  object lblQuantity: TLabel
    Left = 450
    Top = 137
    Width = 21
    Height = 15
    Caption = 'Qty'
  end
  object lblBreaks: TLabel
    Left = 100
    Top = 162
    Width = 3
    Height = 15
  end
  object lblSummary: TLabel
    Left = 100
    Top = 52
    Width = 3
    Height = 15
  end
  object lblPending: TLabel
    Left = 100
    Top = 72
    Width = 3
    Height = 15
  end
  object lblOrderTotal: TLabel
    Left = 16
    Top = 367
    Width = 61
    Height = 15
    Caption = 'Order total'
  end
  object lblAsOf: TLabel
    Left = 212
    Top = 367
    Width = 32
    Height = 15
    Caption = 'As of'
  end
  object lblInputError: TLabel
    Left = 100
    Top = 428
    Width = 3
    Height = 15
    Font.Charset = DEFAULT_CHARSET
    Font.Color = clRed
    Font.Height = -12
    Font.Name = 'Segoe UI'
    Font.Style = []
    ParentFont = False
  end
  object lblAvailable: TLabel
    Left = 16
    Top = 468
    Width = 3
    Height = 15
  end
  object lblShipment: TLabel
    Left = 16
    Top = 488
    Width = 3
    Height = 15
  end
  object lblAmendment: TLabel
    Left = 16
    Top = 508
    Width = 3
    Height = 15
  end
  object lblAmending: TLabel
    Left = 260
    Top = 331
    Width = 3
    Height = 15
  end
  object lblDecision: TLabel
    Left = 16
    Top = 533
    Width = 4
    Height = 32
    Font.Charset = DEFAULT_CHARSET
    Font.Color = clWindowText
    Font.Height = -27
    Font.Name = 'Segoe UI'
    Font.Style = [fsBold]
    ParentFont = False
  end
  object lblReason: TLabel
    Left = 16
    Top = 573
    Width = 608
    Height = 70
    AutoSize = False
    WordWrap = True
  end
  object lblSavedOrders: TLabel
    Left = 16
    Top = 99
    Width = 71
    Height = 15
    Caption = 'Saved orders'
    FocusControl = cbSavedOrders
  end
  object cbCustomer: TComboBox
    Left = 100
    Top = 16
    Width = 524
    Height = 23
    Style = csDropDownList
    TabOrder = 0
    OnChange = cbCustomerChange
  end
  object cbSavedOrders: TComboBox
    Left = 100
    Top = 96
    Width = 524
    Height = 23
    Style = csDropDownList
    TabOrder = 1
    OnChange = cbSavedOrdersChange
    OnCloseUp = cbSavedOrdersCloseUp
    OnKeyDown = cbSavedOrdersKeyDown
    OnKeyPress = cbSavedOrdersKeyPress
  end
  object cbProduct: TComboBox
    Left = 100
    Top = 134
    Width = 330
    Height = 23
    Style = csDropDownList
    TabOrder = 2
    OnChange = cbProductChange
  end
  object edQuantity: TEdit
    Left = 478
    Top = 134
    Width = 60
    Height = 23
    TabOrder = 3
  end
  object btnAddLine: TButton
    Left = 546
    Top = 133
    Width = 78
    Height = 25
    Caption = 'Add'
    TabOrder = 4
    OnClick = btnAddLineClick
  end
  object lvLines: TListView
    Left = 16
    Top = 188
    Width = 608
    Height = 130
    Columns = <
      item
        Caption = 'Product'
        Width = 205
      end
      item
        Alignment = taRightJustify
        Caption = 'Qty'
        Width = 40
      end
      item
        Alignment = taRightJustify
        Caption = 'Priced as'
        Width = 60
      end
      item
        Alignment = taRightJustify
        Caption = 'Unit'
        Width = 55
      end
      item
        Alignment = taRightJustify
        Caption = 'Break'
        Width = 45
      end
      item
        Alignment = taRightJustify
        Caption = 'Line'
        Width = 70
      end
      item
        Alignment = taRightJustify
        Caption = 'Alloc'
        Width = 50
      end
      item
        Alignment = taRightJustify
        Caption = 'Short'
        Width = 50
      end>
    ReadOnly = True
    RowSelect = True
    TabOrder = 5
    ViewStyle = vsReport
  end
  object btnRemoveLine: TButton
    Left = 16
    Top = 326
    Width = 100
    Height = 25
    Caption = 'Remove line'
    TabOrder = 6
    OnClick = btnRemoveLineClick
  end
  object edOrderTotal: TEdit
    Left = 100
    Top = 364
    Width = 100
    Height = 23
    TabOrder = 8
  end
  object btnCheck: TButton
    Left = 534
    Top = 363
    Width = 90
    Height = 25
    Caption = 'Check'
    Default = True
    TabOrder = 11
    OnClick = btnCheckClick
  end
  object dtAsOf: TDateTimePicker
    Left = 252
    Top = 364
    Width = 110
    Height = 23
    Date = 46000.000000000000000000
    Time = 46000.000000000000000000
    TabOrder = 9
    OnChange = dtAsOfChange
  end
  object chkShipPartial: TCheckBox
    Left = 376
    Top = 366
    Width = 150
    Height = 19
    Caption = 'Ship what'#39's in stock'
    Enabled = False
    TabOrder = 10
    OnClick = chkShipPartialClick
  end
  object btnAmend: TButton
    Left = 124
    Top = 326
    Width = 120
    Height = 25
    Caption = 'Start amendment'
    Enabled = False
    TabOrder = 7
    OnClick = btnAmendClick
  end

  object lblOrderNumber: TLabel
    Left = 16
    Top = 400
    Width = 71
    Height = 15
    Caption = 'Order number'
  end
  object lblSaved: TLabel
    Left = 100
    Top = 448
    Width = 3
    Height = 15
  end
  object edOrderNumber: TEdit
    Left = 100
    Top = 397
    Width = 80
    Height = 23
    TabOrder = 13
  end
  object btnLoadOrder: TButton
    Left = 188
    Top = 396
    Width = 90
    Height = 25
    Caption = 'Load order'
    TabOrder = 14
    OnClick = btnLoadOrderClick
  end
  object btnCancelOrder: TButton
    Left = 286
    Top = 396
    Width = 100
    Height = 25
    Caption = 'Cancel order'
    Enabled = False
    TabOrder = 15
    OnClick = btnCancelOrderClick
  end
  object btnDispatchOrder: TButton
    Left = 394
    Top = 396
    Width = 100
    Height = 25
    Caption = 'Dispatch order'
    Enabled = False
    TabOrder = 16
    OnClick = btnDispatchOrderClick
  end
  object btnSave: TButton
    Left = 504
    Top = 396
    Width = 120
    Height = 25
    Caption = 'Save order'
    Enabled = False
    TabOrder = 12
    OnClick = btnSaveClick
  end
end
